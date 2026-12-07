import AppKit
import Foundation

/// Leftovers of apps that are no longer on this Mac: entries in the user's
/// Library named exactly after a bundle id that no installed app, helper or
/// extension carries. Nothing is matched by name or prefix, Apple's own ids
/// are never offered, and an id that shares its developer with an installed
/// app (`com.google.Keystone` beside Chrome) is listed but not selected.
enum OrphanScanner {
    /// Folders where apps keep data under their bundle id, and the suffix the
    /// entry carries there.
    static let roots: [(folder: String, suffix: String)] = [
        ("Application Support", ""),
        ("Caches", ""),
        ("Containers", ""),
        ("Application Scripts", ""),
        ("HTTPStorages", ""),
        ("HTTPStorages", ".binarycookies"),
        ("WebKit", ""),
        ("Logs", ""),
        ("Cookies", ".binarycookies"),
        ("Preferences", ".plist"),
        ("Saved Application State", ".savedState"),
    ]

    struct Context {
        var installedIDs: Set<String>
        var runningIDs: Set<String>
        var teams: Set<String>
        var minimumAge: TimeInterval = 30 * 86_400
        var now = Date()
    }

    static func currentContext() -> Context {
        Context(
            installedIDs: InstalledApps.bundleIDs(),
            runningIDs: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)),
            teams: InstalledApps.teams()
        )
    }

    static func scan(home: String = NSHomeDirectory(), context: Context? = nil,
                     loginItems: [LoginItem]? = nil,
                     launchServicesKnows: (String) -> Bool = OrphanScanner.launchServicesKnows) -> [Residue] {
        let ctx = context ?? currentContext()
        let fm = FileManager.default
        let lib = "\(home)/Library"
        let installedLower = Set(ctx.installedIDs.map { $0.lowercased() })
        let runningLower = Set(ctx.runningIDs.map { $0.lowercased() })
        let vendors = Set(ctx.installedIDs.compactMap(vendor))
        var found: [Residue] = []
        var seen = Set<String>()

        func consider(_ path: String, id rawID: String, kind: Residue.Kind = .ownID) {
            // `TEAMID.<id>` (App Groups, Application Scripts of extensions):
            // a developer with an app installed here still owns it.
            var id = rawID
            if let dot = id.firstIndex(of: "."), ResidueScanner.isTeamID(String(id[..<dot])) {
                guard !ctx.teams.contains(String(id[..<dot])) else { return }
                id = String(id[id.index(after: dot)...])
            }
            // `group.<id>` / `groups.<id>` name an App Group after its app.
            for prefix in ["group.", "groups."] where id.lowercased().hasPrefix(prefix) {
                id = String(id.dropFirst(prefix.count))
            }
            // Three parts at least (com.vendor.app): two-part names such as
            // "node.js" are folders of command-line tools, not bundle ids.
            guard !seen.contains(path), ResidueScanner.isReverseDNS(id),
                  id.split(separator: ".").count >= 3 else { return }
            let lower = id.lowercased()
            guard !lower.hasPrefix("com.apple."), !lower.hasPrefix("group.com.apple."),
                  !belongs(lower, to: installedLower), !belongs(lower, to: runningLower),
                  !launchServicesKnows(id)
            else { return }
            seen.insert(path)
            let modified = modificationDate(path)
            let age = modified.map { ctx.now.timeIntervalSince($0) } ?? 0
            let sameVendor = vendor(id).map(vendors.contains) ?? false
            var note = "sem app instalado"
            if let modified { note += " · usado \(relative(modified, now: ctx.now))" }
            if sameVendor { note += " · mesmo fabricante de um app instalado" }
            // Recent writes mean something still uses it; a vendor's other app
            // may share it. Both stay listed for the person to decide.
            let preselect = !sameVendor && age >= ctx.minimumAge && kind == .ownID
            found.append(Residue(path: path, kind: kind, appName: id, note: note, preselected: preselect))
        }

        for root in roots {
            let dir = "\(lib)/\(root.folder)"
            for entry in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !entry.hasPrefix(".") {
                guard root.suffix.isEmpty ? !entry.contains(".plist") : entry.hasSuffix(root.suffix) else { continue }
                let id = root.suffix.isEmpty ? entry : String(entry.dropLast(root.suffix.count))
                consider("\(dir)/\(entry)", id: id)
            }
        }

        // App Groups signed by a developer with no app left here.
        let groups = "\(lib)/Group Containers"
        for entry in (try? fm.contentsOfDirectory(atPath: groups)) ?? [] {
            let parts = entry.split(separator: ".", maxSplits: 1)
            guard parts.count == 2, ResidueScanner.isTeamID(String(parts[0])),
                  !ctx.teams.contains(String(parts[0])) else { continue }
            consider("\(groups)/\(entry)", id: String(parts[1]), kind: .shared)
        }

        // Launch agents whose program is gone.
        let agents = "\(lib)/LaunchAgents"
        for entry in (try? fm.contentsOfDirectory(atPath: agents)) ?? [] where entry.hasSuffix(".plist") {
            let path = "\(agents)/\(entry)"
            guard let program = LaunchAgents.program(of: path), program.hasPrefix("/"),
                  !fm.fileExists(atPath: program) else { continue }
            let label = String(entry.dropLast(6))
            guard !label.lowercased().hasPrefix("com.apple.") else { continue }
            seen.insert(path)
            found.append(Residue(path: path, kind: .ownID, appName: label,
                                 note: "agente de inicialização de um programa que não existe mais",
                                 preselected: true))
        }

        // Login items that open something that is gone.
        for item in loginItems ?? LoginItems.list() where item.isGhost {
            found.append(Residue(path: item.path, kind: .loginItem, appName: item.name))
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// The id, its parent ids and its children all count as the same family:
    /// `com.x.app.helper` is the app's, and so is `com.x` for `com.x.app`.
    static func belongs(_ id: String, to installed: Set<String>) -> Bool {
        if installed.contains(id) { return true }
        var parts = id.split(separator: ".")
        while parts.count > 2 {
            parts.removeLast()
            if installed.contains(parts.joined(separator: ".")) { return true }
        }
        let prefix = id + "."
        return installed.contains { $0.hasPrefix(prefix) }
    }

    /// `com.google` for `com.google.Chrome`: the developer part of an id.
    static func vendor(_ id: String) -> String? {
        let parts = id.lowercased().split(separator: ".")
        guard parts.count >= 3 else { return nil }
        return parts.prefix(2).joined(separator: ".")
    }

    static func launchServicesKnows(_ id: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return false }
        return !url.path.contains("/.Trash/") && FileManager.default.fileExists(atPath: url.path)
    }

    private static func modificationDate(_ path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
    }

    private static func relative(_ date: Date, now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
