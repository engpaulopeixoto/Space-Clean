import AppKit
import Foundation
import Observation
import UserNotifications

/// Keys of the app's own settings (Ajustes do Space Clean, ⌘,).
enum Prefs {
    static let watchApps = "watchAppsForLeftovers"
    static let lowDiskAlert = "lowDiskAlert"
    static let lowDiskGB = "lowDiskThresholdGB"
    static let schedule = "cleanSchedule"
    static let lastScheduledScan = "lastScheduledScan"
    static let lastLowDiskAlert = "lastLowDiskAlert"
    static let checkAppUpdates = "checkAppUpdates"
    static let lastAppUpdateCheck = "lastAppUpdateCheck"
    static let appearance = "appearance"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            watchApps: true,
            lowDiskAlert: true,
            lowDiskGB: 15,
            schedule: "off",
            checkAppUpdates: true,
            appearance: AppAppearance.system.rawValue,
        ])
    }
}

/// Clara, Escura or the system's choice (Ajustes do Sistema › Aparência).
/// Set on the whole app, so the window, the menu bar panel and Ajustes
/// change together.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Automática (igual ao Mac)"
        case .light: "Clara"
        case .dark: "Escura"
        }
    }

    /// The saved choice; SPACECLEAN_APPEARANCE=light|dark overrides it, a
    /// development aid for screenshots.
    static var current: AppAppearance {
        if let forced = ProcessInfo.processInfo.environment["SPACECLEAN_APPEARANCE"].flatMap(AppAppearance.init) {
            return forced
        }
        return UserDefaults.standard.string(forKey: Prefs.appearance).flatMap(AppAppearance.init) ?? .system
    }

    @MainActor
    static func apply(_ choice: AppAppearance = current) {
        switch choice {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Opens the main window from code that has no SwiftUI environment (a
/// notification click). The menu bar icon, which always exists, hands over
/// its `openWindow` action at launch.
@MainActor
enum WindowOpener {
    static var openMain: (() -> Void)?
    /// Set once the user asks for the window, so a login launch stops
    /// closing the windows that appear in its first seconds.
    static var userAsked = false

    /// `request` is an `AppSection` raw value or "leftovers" (Apps › Resíduos).
    static func show(_ section: AppSection? = nil, request: String? = nil) {
        userAsked = true
        if let wanted = request ?? section?.rawValue { UserDefaults.standard.set(wanted, forKey: "requestedSection") }
        if let window = NSApp.windows.first(where: { AppDelegate.isMainWindow($0) && ($0.isVisible || $0.isMiniaturized) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openMain?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Notifications

/// Local notifications ("Space Clean" in Ajustes › Notificações). Clicking one
/// opens the screen it is about.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Notifier()

    /// A packaged app only: `swift run` has no bundle to notify from.
    private var available: Bool { Bundle.main.bundleIdentifier != nil }

    func setUp() {
        guard available else { return }
        UNUserNotificationCenter.current().delegate = self
    }

    func post(id: String, title: String, body: String, section: AppSection, request: String? = nil) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.userInfo = ["section": request ?? section.rawValue]
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let raw = response.notification.request.content.userInfo["section"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated { WindowOpener.show(request: raw) }
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

// MARK: - Apps dragged to the Trash

/// An app that left the Applications folder outside Space Clean, with what
/// it left behind.
struct RemovedApp: Identifiable, Hashable {
    let name: String
    let bundleID: String
    let path: String
    var residues: [Residue]
    var id: String { path }
}

/// Watches /Applications and ~/Applications. When an app disappears (dragged
/// to the Trash, deleted by its own uninstaller), it looks for that app's
/// leftovers and offers to remove them, as a notification and in the window.
@MainActor
@Observable
final class AppWatcher {
    static let shared = AppWatcher()

    /// Removed apps with leftovers, waiting for the person to look.
    var pending: [RemovedApp] = []
    var selection = Set<String>()
    private(set) var working = false
    private(set) var note = ""

    private var known: [String: (id: String, name: String)] = [:]
    private var sources: [DispatchSourceFileSystemObject] = []
    private var debounce: DispatchWorkItem?
    /// Bundle ids Space Clean itself is uninstalling; its own flow checks them.
    private var ignored: [String: Date] = [:]

    private let roots = ["/Applications", NSHomeDirectory() + "/Applications"]

    func start() {
        guard sources.isEmpty else { return }
        known = Self.snapshot(roots)
        for root in roots {
            let fd = open(root, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                                   queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.scheduleCheck() }
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
    }

    func stop() {
        sources.forEach { $0.cancel() }
        sources = []
    }

    /// The uninstall flow tells the watcher about apps it is removing.
    func ignore(bundleIDs: [String]) {
        for id in bundleIDs { ignored[id] = Date() }
    }

    func dismiss(_ app: RemovedApp) {
        pending.removeAll { $0.id == app.id }
    }

    func trashSelected() {
        let chosen = pending.flatMap(\.residues).filter { selection.contains($0.id) && $0.trashable }
        guard !chosen.isEmpty else { return }
        working = true
        Task {
            let outcome = await Task.detached { ResidueScanner.trash(chosen) }.value
            note = ResidueText.outcome(moved: outcome.moved.count, failed: outcome.failed.map(\.1))
            let movedIDs = Set(outcome.moved.map(\.id))
            pending = pending.compactMap { app in
                var app = app
                app.residues.removeAll { movedIDs.contains($0.id) }
                return app.residues.isEmpty ? nil : app
            }
            selection.subtract(movedIDs)
            working = false
        }
    }

    private func scheduleCheck() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.check() }
        }
        debounce = work
        // An app copy or a Trash move fires several events; wait for quiet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func check() {
        let now = Self.snapshot(roots)
        let gone = known.filter { now[$0.key] == nil }
        known = now
        ignored = ignored.filter { Date().timeIntervalSince($0.value) < 600 }
        guard UserDefaults.standard.bool(forKey: Prefs.watchApps) else { return }
        let candidates = gone.filter { ignored[$0.value.id] == nil }
        guard !candidates.isEmpty else { return }
        Task {
            let found = await Task.detached { () -> [RemovedApp] in
                let teams = InstalledApps.teams()
                let logins = LoginItems.list()
                return candidates.compactMap { path, info in
                    // Replaced by an update, or another copy still installed.
                    guard !ResidueScanner.appStillPresent(bundleID: info.id) else { return nil }
                    let residues = ResidueScanner.scan(bundleID: info.id, name: info.name, appPath: path,
                                                       teams: teams, loginItems: logins)
                    return residues.isEmpty ? nil : RemovedApp(name: info.name, bundleID: info.id, path: path,
                                                                residues: residues)
                }
            }.value
            for app in found where !pending.contains(where: { $0.id == app.id }) {
                pending.append(app)
                selection.formUnion(app.residues.filter(\.preselected).map(\.id))
                Notifier.shared.post(
                    id: "removed-\(app.bundleID)",
                    title: "\(app.name) foi removido",
                    body: app.residues.count == 1
                        ? "Sobrou 1 item dele no Mac. Clique para limpar."
                        : "Sobraram \(app.residues.count) itens dele no Mac. Clique para limpar.",
                    section: .apps,
                    request: "leftovers"
                )
            }
        }
    }

    /// Path to (bundle id, name) for each app directly in the roots.
    nonisolated static func snapshot(_ roots: [String]) -> [String: (id: String, name: String)] {
        var map: [String: (id: String, name: String)] = [:]
        for root in roots {
            for entry in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] where entry.hasSuffix(".app") {
                let path = "\(root)/\(entry)"
                guard let bundle = Bundle(path: path), let id = bundle.bundleIdentifier else { continue }
                let name = (bundle.infoDictionary?["CFBundleName"] as? String) ?? String(entry.dropLast(4))
                map[path] = (id, name)
            }
        }
        return map
    }
}

// MARK: - Low disk space

/// Checks the free space every half hour and warns once a day when it falls
/// below the chosen limit.
@MainActor
final class DiskWatch {
    static let shared = DiskWatch()
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { _ in
            MainActor.assumeIsolated { DiskWatch.shared.check() }
        }
    }

    /// Free bytes and whether they are under the limit.
    static func status() -> (free: Int64, low: Bool)? {
        guard let free = DiskSpace.free() else { return nil }
        let limit = Int64(max(UserDefaults.standard.integer(forKey: Prefs.lowDiskGB), 1)) * 1_000_000_000
        return (free, free < limit)
    }

    func check() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Prefs.lowDiskAlert), let status = Self.status(), status.low else { return }
        let last = defaults.object(forKey: Prefs.lastLowDiskAlert) as? Date ?? .distantPast
        // A clock moved back makes the last alert look like the future: alert.
        let age = Date().timeIntervalSince(last)
        guard age < 0 || age > 86_400 else { return }
        defaults.set(Date(), forKey: Prefs.lastLowDiskAlert)
        Notifier.shared.post(
            id: "low-disk",
            title: "Pouco espaço no disco",
            body: "Restam \(ByteFormat.string(status.free)) livres. Abra o Space Clean para ver o que dá para limpar.",
            section: .clean
        )
    }
}

// MARK: - Scheduled scan

/// A weekly or monthly preview of `sc clean`. It never removes anything on
/// its own: it runs the dry run and tells the person how much could be freed;
/// the cleanup itself still starts from the Limpar screen.
@MainActor
final class CleanSchedule {
    enum Frequency: String, CaseIterable, Identifiable {
        case off, weekly, monthly
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: "Desligada"
            case .weekly: "Toda semana"
            case .monthly: "Todo mês"
            }
        }
        var interval: TimeInterval? {
            switch self {
            case .off: nil
            case .weekly: 7 * 86_400
            case .monthly: 30 * 86_400
            }
        }
    }

    static let shared = CleanSchedule()
    private var timer: Timer?
    private var running = false
    weak var engine: SCEngine?

    func start(engine: SCEngine) {
        self.engine = engine
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { CleanSchedule.shared.tick() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            MainActor.assumeIsolated { CleanSchedule.shared.tick() }
        }
    }

    static var frequency: Frequency {
        Frequency(rawValue: UserDefaults.standard.string(forKey: Prefs.schedule) ?? "") ?? .off
    }

    static var nextRun: Date? {
        guard let interval = frequency.interval else { return nil }
        let last = UserDefaults.standard.object(forKey: Prefs.lastScheduledScan) as? Date
        return (last ?? Date()).addingTimeInterval(last == nil ? 0 : interval)
    }

    func tick() {
        guard !running, let engine, let interval = Self.frequency.interval else { return }
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: Prefs.lastScheduledScan) as? Date
        guard last == nil || Date().timeIntervalSince(last!) >= interval || Date() < last! else { return }
        running = true
        Task {
            var summary: String?
            var total: Int64 = 0
            do {
                for try await line in engine.stream(["clean", "--dry-run"]) {
                    if let range = line.range(of: "Espaço potencial:") ?? line.range(of: "Potential space:") {
                        summary = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    }
                    let parts = line.components(separatedBy: " · ")
                    if parts.count > 1, let bytes = ByteParse.lastSize(in: parts.dropFirst().joined()) { total += bytes }
                }
            } catch {}
            defaults.set(Date(), forKey: Prefs.lastScheduledScan)
            running = false
            let amount = summary ?? (total > 0 ? ByteFormat.string(total) : nil)
            guard let amount else { return }
            Notifier.shared.post(
                id: "scheduled-clean",
                title: "Hora da limpeza",
                body: "O Space Clean encontrou \(amount) que podem ser liberados. Clique para revisar e limpar.",
                section: .clean
            )
        }
    }
}

// MARK: - App updates

/// Looks for a newer Space Clean app among the GitHub releases (tags
/// `app-v<x.y.z>`), once a day when allowed. It only reports; the person
/// downloads the new .dmg from the release page.
@MainActor
@Observable
final class AppVersionCheck {
    static let shared = AppVersionCheck()
    static let releasesURL = URL(string: "https://github.com/engpaulopeixoto/Space-Clean/releases")!

    private(set) var latest: String?
    private(set) var pageURL: URL?
    private(set) var checking = false
    private(set) var lastError: String?

    static var current: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    var updateAvailable: Bool {
        guard let latest else { return false }
        return Self.compare(latest, Self.current) == .orderedDescending
    }

    func startDaily() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Prefs.checkAppUpdates) else { return }
        let last = defaults.object(forKey: Prefs.lastAppUpdateCheck) as? Date ?? .distantPast
        let age = Date().timeIntervalSince(last)
        guard age < 0 || age > 86_400 else { return }
        Task { await check(notify: true) }
    }

    func check(notify: Bool = false) async {
        checking = true
        lastError = nil
        defer { checking = false }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/engpaulopeixoto/Space-Clean/releases?per_page=30")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Space Clean app", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10
        struct Release: Decodable {
            let tag_name: String
            let html_url: String
            let draft: Bool?
            let prerelease: Bool?
        }
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let releases = try JSONDecoder().decode([Release].self, from: data)
            let apps = releases.filter { $0.tag_name.hasPrefix("app-v") && $0.draft != true && $0.prerelease != true }
            let best = apps.max { Self.compare(String($0.tag_name.dropFirst(5)), String($1.tag_name.dropFirst(5))) == .orderedAscending }
            latest = best.map { String($0.tag_name.dropFirst(5)) } ?? Self.current
            pageURL = best.flatMap { URL(string: $0.html_url) }
            UserDefaults.standard.set(Date(), forKey: Prefs.lastAppUpdateCheck)
            if notify, updateAvailable, let latest {
                Notifier.shared.post(id: "app-update", title: "Nova versão do Space Clean",
                                     body: "A versão \(latest) está disponível.", section: .clean)
            }
        } catch {
            lastError = "Não foi possível consultar o GitHub."
        }
    }

    /// Checks now and answers in a dialog: opens the release page when there
    /// is a newer version.
    func checkAndReport() async {
        await check()
        let alert = NSAlert()
        if updateAvailable, let latest {
            alert.messageText = "Space Clean \(latest) está disponível"
            alert.informativeText = "Você usa a versão \(Self.current). Baixe o novo .dmg na página da versão."
            alert.addButton(withTitle: "Abrir a página")
            alert.addButton(withTitle: "Depois")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(pageURL ?? Self.releasesURL)
            }
        } else {
            alert.messageText = lastError ?? "Você já tem a versão mais recente"
            alert.informativeText = lastError == nil ? "Space Clean \(Self.current)." : "Tente de novo mais tarde."
            alert.runModal()
        }
    }

    /// Numeric comparison of dotted versions ("1.10.0" > "1.9.2").
    nonisolated static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let left = a.split(separator: ".").map { Int($0) ?? 0 }
        let right = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(left.count, right.count) {
            let l = i < left.count ? left[i] : 0
            let r = i < right.count ? right[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
}
