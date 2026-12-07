import AppKit
import Foundation

/// An app with a newer version than the one installed, and where it comes from.
///
/// Each source updates through its own official path: Homebrew through
/// `brew upgrade --cask`, the App Store in the App Store, and Sparkle apps
/// through their own updater. Space Clean never replaces an app bundle itself.
struct AppUpdate: Identifiable, Hashable {
    enum Source: String, CaseIterable {
        case homebrew = "Homebrew"
        case appStore = "App Store"
        case sparkle = "Sparkle"
    }

    let id: String
    let name: String
    let path: String?
    let source: Source
    let installed: String
    let available: String
    /// Homebrew cask token, for `brew upgrade --cask`.
    let caskToken: String?
    /// App Store page, opened in the App Store app.
    let storeURL: URL?
    /// Release notes or download page, when the source gives one.
    let notesURL: URL?
}

/// One app bundle found on disk.
struct InstalledBundle: Sendable {
    let path: String
    let name: String
    let bundleID: String
    let shortVersion: String
    let buildVersion: String
    let fromAppStore: Bool
    let feedURL: URL?
}

enum VersionCompare {
    /// Compares dotted versions number by number ("1.10" > "1.9"); text parts
    /// compare as text. Returns true when `candidate` is newer than `current`.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = parts(candidate), b = parts(current)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : "0"
            let y = index < b.count ? b[index] : "0"
            if let nx = Int(x), let ny = Int(y) {
                if nx != ny { return nx > ny }
            } else if x != y {
                return x.compare(y, options: .numeric) == .orderedDescending
            }
        }
        return false
    }

    private static func parts(_ version: String) -> [String] {
        version
            .trimmingCharacters(in: .whitespaces)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }
}

/// Finds updates for the apps in /Applications and ~/Applications.
enum AppUpdateChecker {
    struct Result {
        var updates: [AppUpdate] = []
        var checkedCount = 0
        var notes: [String] = []
    }

    static func check() async -> Result {
        let bundles = scanBundles()
        var result = Result()
        result.checkedCount = bundles.count

        let brew = await homebrewUpdates()
        result.updates += brew.updates
        if let note = brew.note { result.notes.append(note) }

        // An app Homebrew manages is checked only there, so it is never listed
        // twice and never updated around Homebrew's back.
        let rest = bundles.filter { !brew.managedPaths.contains($0.path) }

        async let store = appStoreUpdates(rest.filter(\.fromAppStore))
        async let sparkle = sparkleUpdates(rest.filter { !$0.fromAppStore && $0.feedURL != nil })
        result.updates += await store
        result.updates += await sparkle

        result.updates.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return result
    }

    // MARK: Bundles

    static func scanBundles() -> [InstalledBundle] {
        let fm = FileManager.default
        let roots = ["/Applications", fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        var paths: [String] = []
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where !item.hasPrefix(".") {
                let path = (root as NSString).appendingPathComponent(item)
                if item.hasSuffix(".app") {
                    paths.append(path)
                } else if let inner = try? fm.contentsOfDirectory(atPath: path) {
                    // One folder down, as in /Applications/Utilities or a vendor folder.
                    paths += inner.filter { $0.hasSuffix(".app") }.map { (path as NSString).appendingPathComponent($0) }
                }
            }
        }
        return paths.compactMap { path in
            guard let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") as? [String: Any],
                  let bundleID = info["CFBundleIdentifier"] as? String else { return nil }
            let short = (info["CFBundleShortVersionString"] as? String) ?? ""
            let build = (info["CFBundleVersion"] as? String) ?? short
            let name = (info["CFBundleDisplayName"] as? String)
                ?? (info["CFBundleName"] as? String)
                ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let receipt = fm.fileExists(atPath: path + "/Contents/_MASReceipt/receipt")
            let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:))
            return InstalledBundle(path: path, name: name, bundleID: bundleID, shortVersion: short,
                                   buildVersion: build, fromAppStore: receipt, feedURL: feed)
        }
    }

    // MARK: Homebrew

    static var brewPath: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var brewEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["NONINTERACTIVE"] = "1"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        return env
    }

    struct BrewResult {
        var updates: [AppUpdate] = []
        var managedPaths: Set<String> = []
        var note: String?
    }

    private struct CaskInfo: Decodable {
        let token: String
        let name: [String]
        let version: String
        let installed: String?
        let homepage: String?
        let artifacts: [Artifact]

        /// Artifacts are a list of one-key objects; only `app` names matter here.
        struct Artifact: Decodable {
            let app: [String]?
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: AnyKey.self)
                if let key = AnyKey(stringValue: "app"), container.contains(key) {
                    app = (try? container.decode([AppName].self, forKey: key))?.compactMap(\.name)
                } else {
                    app = nil
                }
            }
        }

        /// An `app` entry is a name, or a name with a `target` object.
        struct AppName: Decodable {
            let name: String?
            init(from decoder: Decoder) throws {
                name = try? decoder.singleValueContainer().decode(String.self)
            }
        }
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private struct OutdatedReport: Decodable {
        struct Cask: Decodable {
            let name: String
            let installedVersions: [String]
            let currentVersion: String
            enum CodingKeys: String, CodingKey {
                case name
                case installedVersions = "installed_versions"
                case currentVersion = "current_version"
            }
        }
        let casks: [Cask]
    }

    private struct InfoReport: Decodable {
        let casks: [CaskInfo]
    }

    static func homebrewUpdates() async -> BrewResult {
        guard let brew = brewPath else { return BrewResult() }
        var result = BrewResult()

        // Refresh the cask list first, so "outdated" compares with today's versions.
        if (try? await run(brew, ["update", "--quiet"], timeout: 120)) == nil {
            result.note = "Não foi possível atualizar a lista do Homebrew; as versões podem estar desatualizadas."
        }

        guard let infoData = try? await run(brew, ["info", "--cask", "--installed", "--json=v2"], timeout: 60),
              let info = try? JSONDecoder().decode(InfoReport.self, from: infoData) else {
            return result
        }
        var appsByToken: [String: [String]] = [:]
        for cask in info.casks {
            let apps = cask.artifacts.compactMap(\.app).flatMap { $0 }
            appsByToken[cask.token] = apps
            for app in apps {
                result.managedPaths.insert("/Applications/" + app)
                result.managedPaths.insert(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/" + app).path)
            }
        }

        guard let outdatedData = try? await run(brew, ["outdated", "--cask", "--json=v2"], timeout: 60),
              let outdated = try? JSONDecoder().decode(OutdatedReport.self, from: outdatedData) else {
            return result
        }
        let infoByToken = Dictionary(info.casks.map { ($0.token, $0) }, uniquingKeysWith: { a, _ in a })
        for cask in outdated.casks {
            let details = infoByToken[cask.name]
            let appName = appsByToken[cask.name]?.first
            let path = appName.map { "/Applications/" + $0 }.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
            let name = details?.name.first
                ?? appName.map { ($0 as NSString).deletingPathExtension }
                ?? cask.name
            result.updates.append(AppUpdate(
                id: "brew:" + cask.name,
                name: name,
                path: path,
                source: .homebrew,
                installed: cask.installedVersions.last ?? "?",
                available: cask.currentVersion,
                caskToken: cask.name,
                storeURL: nil,
                notesURL: details?.homepage.flatMap(URL.init(string:))
            ))
        }
        return result
    }

    // MARK: App Store

    private struct LookupReport: Decodable {
        struct Item: Decodable {
            let version: String
            let trackViewUrl: String?
            let minimumOsVersion: String?
        }
        let results: [Item]
    }

    private static func appStoreUpdates(_ bundles: [InstalledBundle]) async -> [AppUpdate] {
        let country = (Locale.current.region?.identifier ?? "US").lowercased()
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return await withTaskGroup(of: AppUpdate?.self) { group in
            for bundle in bundles {
                group.addTask {
                    var components = URLComponents(string: "https://itunes.apple.com/lookup")!
                    components.queryItems = [
                        URLQueryItem(name: "bundleId", value: bundle.bundleID),
                        URLQueryItem(name: "country", value: country),
                        URLQueryItem(name: "entity", value: "macSoftware"),
                    ]
                    guard let url = components.url,
                          let data = try? await fetch(url),
                          let item = (try? JSONDecoder().decode(LookupReport.self, from: data))?.results.first,
                          VersionCompare.isNewer(item.version, than: bundle.shortVersion) else { return nil }
                    // A version this macOS cannot run is not an update for this Mac.
                    if let minimum = item.minimumOsVersion, VersionCompare.isNewer(minimum, than: osVersion) { return nil }
                    let store = item.trackViewUrl
                        .flatMap { URL(string: $0.replacingOccurrences(of: "https://", with: "macappstore://")) }
                    return AppUpdate(
                        id: bundle.path, name: bundle.name, path: bundle.path, source: .appStore,
                        installed: bundle.shortVersion, available: item.version, caskToken: nil,
                        storeURL: store, notesURL: item.trackViewUrl.flatMap(URL.init(string:))
                    )
                }
            }
            var found: [AppUpdate] = []
            for await update in group { if let update { found.append(update) } }
            return found
        }
    }

    // MARK: Sparkle

    private static func sparkleUpdates(_ bundles: [InstalledBundle]) async -> [AppUpdate] {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return await withTaskGroup(of: AppUpdate?.self) { group in
            for bundle in bundles {
                guard let feed = bundle.feedURL, feed.scheme == "https" else { continue }
                group.addTask {
                    guard let data = try? await fetch(feed) else { return nil }
                    let items = AppcastParser.parse(data)
                        .filter { $0.channel == nil }
                        .filter { item in
                            guard let minimum = item.minimumSystemVersion else { return true }
                            return !VersionCompare.isNewer(minimum, than: osVersion)
                        }
                    guard let latest = items.max(by: { VersionCompare.isNewer($1.build, than: $0.build) }) else { return nil }
                    // Sparkle compares the build number (sparkle:version) with CFBundleVersion.
                    guard VersionCompare.isNewer(latest.build, than: bundle.buildVersion) else { return nil }
                    let shown = latest.shortVersion ?? latest.build
                    let installedShown = bundle.shortVersion.isEmpty ? bundle.buildVersion : bundle.shortVersion
                    // Same visible version with a newer build still reads as an update.
                    let available = shown == installedShown ? "\(shown) (\(latest.build))" : shown
                    return AppUpdate(
                        id: bundle.path, name: bundle.name, path: bundle.path, source: .sparkle,
                        installed: installedShown, available: available, caskToken: nil,
                        storeURL: nil, notesURL: latest.notesURL
                    )
                }
            }
            var found: [AppUpdate] = []
            for await update in group { if let update { found.append(update) } }
            return found
        }
    }

    // MARK: Helpers

    static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Space Clean", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    /// Runs a command and returns its stdout; fails on a nonzero exit or after `timeout` seconds.
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = brewEnvironment
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            let collected = DataBox()
            out.fileHandleForReading.readabilityHandler = { handle in
                collected.append(handle.availableData)
            }
            process.terminationHandler = { process in
                out.fileHandleForReading.readabilityHandler = nil
                collected.append(out.fileHandleForReading.readDataToEndOfFile())
                if process.terminationStatus == 0 {
                    continuation.resume(returning: collected.data)
                } else {
                    continuation.resume(throwing: CocoaError(.executableLoad))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
    }
}

final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    func append(_ chunk: Data) { lock.lock(); storage.append(chunk); lock.unlock() }
    var data: Data { lock.lock(); defer { lock.unlock() }; return storage }
}

/// Reads the items of a Sparkle appcast.
final class AppcastParser: NSObject, XMLParserDelegate {
    struct Item {
        var build = ""
        var shortVersion: String?
        var channel: String?
        var minimumSystemVersion: String?
        var notesURL: URL?
    }

    private var items: [Item] = []
    private var current: Item?
    private var text = ""

    static func parse(_ data: Data) -> [Item] {
        let delegate = AppcastParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        parser.parse()
        return delegate.items.filter { !$0.build.isEmpty }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if name == "item" {
            current = Item()
        } else if name == "enclosure", current != nil {
            if let build = attributes["sparkle:version"], current?.build.isEmpty == true { current?.build = build }
            if let short = attributes["sparkle:shortVersionString"], current?.shortVersion == nil { current?.shortVersion = short }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { text = "" }
        guard current != nil else { return }
        switch name {
        case "sparkle:version": if !value.isEmpty { current?.build = value }
        case "sparkle:shortVersionString": if !value.isEmpty { current?.shortVersion = value }
        case "sparkle:channel": current?.channel = value
        case "sparkle:minimumSystemVersion": current?.minimumSystemVersion = value
        case "sparkle:releaseNotesLink", "sparkle:fullReleaseNotesLink":
            if current?.notesURL == nil { current?.notesURL = URL(string: value) }
        case "link":
            if current?.notesURL == nil, let url = URL(string: value), url.scheme == "https" { current?.notesURL = url }
        case "item":
            if let item = current { items.append(item) }
            current = nil
        default: break
        }
    }
}
