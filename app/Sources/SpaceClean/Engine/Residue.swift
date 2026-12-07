import AppKit
import Foundation
import Security

/// A file, folder or login item a removed app left behind, found by the check
/// the app runs after `sc uninstall` finishes, by the watcher on the
/// Applications folder, or by the old-leftovers scan.
struct Residue: Identifiable, Hashable {
    enum Kind: Hashable {
        /// Leaf named exactly after the app's bundle id, in the user's Library.
        case ownID
        /// App Group container: other apps of the same developer may share it.
        case shared
        /// Matched by the app's name, not its id: may belong to something else.
        case byName
        /// Outside the user's Library (needs an administrator to remove).
        case system
        /// A login item ("Abrir ao iniciar") that points at a missing app.
        case loginItem
    }

    let path: String
    let kind: Kind
    /// The app it belongs to, or the login item's name.
    let appName: String
    let note: String
    let preselected: Bool
    var id: String { kind == .loginItem ? "login:\(appName):\(path)" : path }

    /// What the app may remove itself, without an administrator.
    var trashable: Bool { kind != .system }

    init(path: String, kind: Kind, appName: String, note: String? = nil, preselected: Bool? = nil) {
        self.path = path
        self.kind = kind
        self.appName = appName
        self.note = note ?? Self.defaultNote(kind, appName)
        self.preselected = preselected ?? (kind == .ownID || kind == .loginItem)
    }

    private static func defaultNote(_ kind: Kind, _ appName: String) -> String {
        switch kind {
        case .ownID: "do \(appName)"
        case .shared: "compartilhado: outro app do mesmo fabricante pode usar"
        case .byName: "pelo nome: confira antes de remover"
        case .system: "do sistema: precisa de administrador"
        case .loginItem: "item de login \"\(appName)\" de um app que não existe mais"
        }
    }
}

/// Looks for what a removed app left behind. Exact paths only: the bundle id
/// as the whole leaf name, or the app's full name for the few folders apps
/// name after themselves. Nothing is searched by prefix or substring.
enum ResidueScanner {
    /// - Parameters:
    ///   - appPath: where the app was installed, to find login items that
    ///     still point there.
    ///   - teams: Team IDs of the apps still installed (`InstalledApps.teams`);
    ///     an App Group of a developer with no app left starts selected.
    static func scan(bundleID: String, name: String, appPath: String? = nil,
                     home: String = NSHomeDirectory(), systemRoot: String = "",
                     teams: Set<String>? = nil, loginItems: [LoginItem]? = nil) -> [Residue] {
        guard isReverseDNS(bundleID) else { return [] }
        let fm = FileManager.default
        let lib = "\(home)/Library"
        var found: [Residue] = []
        var seen = Set<String>()

        func add(_ residue: Residue) {
            guard !seen.contains(residue.id), residue.kind == .loginItem || exists(residue.path) else { return }
            seen.insert(residue.id)
            found.append(residue)
        }
        func add(_ path: String, _ kind: Residue.Kind) {
            add(Residue(path: path, kind: kind, appName: name))
        }

        let id = bundleID
        for path in [
            "\(lib)/Application Support/\(id)",
            "\(lib)/Caches/\(id)",
            "\(lib)/Logs/\(id)",
            "\(lib)/Containers/\(id)",
            "\(lib)/Application Scripts/\(id)",
            "\(lib)/Preferences/\(id).plist",
            "\(lib)/Saved Application State/\(id).savedState",
            "\(lib)/HTTPStorages/\(id)",
            "\(lib)/HTTPStorages/\(id).binarycookies",
            "\(lib)/WebKit/\(id)",
            "\(lib)/Cookies/\(id).binarycookies",
            "\(lib)/LaunchAgents/\(id).plist",
        ] {
            add(path, .ownID)
        }

        // ByHost preferences: <id>.<host UUID or MAC>.plist. A longer dotted
        // id (a helper's own domain) is not this app's.
        let byHost = "\(lib)/Preferences/ByHost"
        for entry in (try? fm.contentsOfDirectory(atPath: byHost)) ?? [] {
            guard entry.hasPrefix(id + "."), entry.hasSuffix(".plist") else { continue }
            let middle = entry.dropFirst(id.count + 1).dropLast(".plist".count)
            if isHostTag(String(middle)) { add("\(byHost)/\(entry)", .ownID) }
        }

        // The per-user Darwin cache and temp folders.
        if home == NSHomeDirectory() {
            let temp = (NSTemporaryDirectory() as NSString).standardizingPath
            if temp.hasSuffix("/T") {
                let darwin = (temp as NSString).deletingLastPathComponent
                add("\(darwin)/C/\(id)", .ownID)
                add("\(darwin)/T/\(id)", .ownID)
            }
        }

        // App Group containers named exactly <TEAMID>.<id> or group.<id>. A
        // Team ID no installed app carries has nobody left to share with.
        let groups = "\(lib)/Group Containers"
        for entry in (try? fm.contentsOfDirectory(atPath: groups)) ?? [] {
            if entry == "group.\(id)" {
                add("\(groups)/\(entry)", .shared)
            } else if let team = teamPrefix(entry, id: id) {
                let installedTeams = teams ?? InstalledApps.teams()
                if installedTeams.contains(team) {
                    add("\(groups)/\(entry)", .shared)
                } else {
                    add(Residue(path: "\(groups)/\(entry)", kind: .shared, appName: name,
                                note: "compartilhado, mas nenhum outro app desse fabricante está instalado",
                                preselected: true))
                }
            }
        }

        // Folders named after the app itself.
        if isSpecificName(name) {
            for path in [
                "\(lib)/Application Support/\(name)",
                "\(lib)/Caches/\(name)",
                "\(lib)/Logs/\(name)",
            ] {
                add(path, .byName)
            }
        }

        for path in [
            "\(systemRoot)/Library/Application Support/\(id)",
            "\(systemRoot)/Library/Caches/\(id)",
            "\(systemRoot)/Library/Logs/\(id)",
            "\(systemRoot)/Library/Preferences/\(id).plist",
            "\(systemRoot)/Library/LaunchAgents/\(id).plist",
            "\(systemRoot)/Library/LaunchDaemons/\(id).plist",
            "\(systemRoot)/Library/PrivilegedHelperTools/\(id)",
        ] {
            add(path, .system)
        }

        // Login items that still open the removed app.
        if let appPath, !appPath.isEmpty {
            for item in loginItems ?? LoginItems.list() where item.isGhost && item.points(into: appPath) {
                add(Residue(path: item.path, kind: .loginItem, appName: item.name))
            }
        }
        return found
    }

    /// Whether some copy of the app is still installed or running. Then
    /// nothing it left is offered: the data still belongs to that copy.
    static func appStillPresent(bundleID: String) -> Bool {
        if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == bundleID }) { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        // Launch Services can remember an app that is now in the Trash.
        return !url.path.contains("/.Trash/") && FileManager.default.fileExists(atPath: url.path)
    }

    /// Moves the chosen residue to the Trash (login items are removed from
    /// the login list) and records each step in Space Clean's operations log.
    static func trash(_ items: [Residue], home: String = NSHomeDirectory())
        -> (moved: [Residue], failed: [(Residue, String)]) {
        var moved: [Residue] = []
        var failed: [(Residue, String)] = []
        for item in items {
            if item.kind == .loginItem {
                if LoginItems.remove(named: item.appName) {
                    moved.append(item)
                    OperationsLog.append("REMOVED", "login item \(item.appName)", "aponta para \(item.path)", home: home)
                } else {
                    failed.append((item, "o macOS não deixou remover o item de login"))
                }
                continue
            }
            // Never anything outside the user's Library or the Darwin folders.
            guard item.trashable, isRemovablePath(item.path, home: home) else {
                failed.append((item, "fora da Biblioteca do usuário"))
                continue
            }
            // A launch agent keeps running until it is unloaded.
            if item.path.hasPrefix("\(home)/Library/LaunchAgents/"), item.path.hasSuffix(".plist") {
                LaunchAgents.bootout(plist: item.path)
            }
            do {
                var trashed: NSURL?
                try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: &trashed)
                moved.append(item)
                OperationsLog.append("REMOVED", item.path, "resíduo do \(item.appName), Lixeira", home: home)
                OperationsLog.deletion(item.path, home: home)
                if let trashed = trashed as URL? { TrashIndex.record(original: item.path, trashed: trashed.path, home: home) }
            } catch {
                failed.append((item, error.localizedDescription))
                OperationsLog.append("FAILED", item.path, error.localizedDescription, home: home)
            }
        }
        return (moved, failed)
    }

    static func isRemovablePath(_ path: String, home: String) -> Bool {
        let normalized = (path as NSString).standardizingPath
        guard normalized == path, !path.contains("/../") else { return false }
        let library = "\(home)/Library/"
        guard path.hasPrefix(library) || path.hasPrefix("/private/var/folders/") || path.hasPrefix("/var/folders/") else {
            return false
        }
        // Never a top-level Library folder itself.
        let rest = path.hasPrefix(library) ? String(path.dropFirst(library.count)) : ""
        return !path.hasPrefix(library) || rest.contains("/")
    }

    // MARK: - Helpers

    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    static func isReverseDNS(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, id.count <= 255 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }
    }

    /// `ABCDE12345.<id>`: a ten-character uppercase Team ID, then the id.
    static func teamPrefix(_ entry: String, id: String) -> String? {
        guard entry.hasSuffix("." + id) else { return nil }
        let team = String(entry.dropLast(id.count + 1))
        return isTeamID(team) ? team : nil
    }

    static func isTeamID(_ text: String) -> Bool {
        text.count == 10 && text.unicodeScalars.allSatisfy {
            CharacterSet.uppercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0)
        }
    }

    /// A ByHost tag: the host UUID (36) or the old 12-hex Ethernet address.
    private static func isHostTag(_ tag: String) -> Bool {
        if UUID(uuidString: tag) != nil { return true }
        return tag.count == 12 && tag.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }
    }

    /// Names too short or too common to stand for one app (a folder called
    /// "Data" or "Code" may belong to anything).
    static func isSpecificName(_ name: String) -> Bool {
        let common: Set<String> = [
            "app", "apps", "code", "data", "cache", "caches", "logs", "files", "helper", "update",
            "updater", "settings", "config", "temp", "tmp", "shared", "common", "support", "plugins",
            "google", "microsoft", "apple", "adobe", "mozilla", "electron", "java", "python", "node",
        ]
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.count >= 4 && !common.contains(trimmed.lowercased()) && !trimmed.contains("/")
    }
}

// MARK: - Installed apps

/// What is installed now: bundle ids (with their embedded helpers) and the
/// Team IDs that signed them.
enum InstalledApps {
    static let roots = [
        "/Applications", "/Applications/Utilities", "/System/Applications",
        "/System/Applications/Utilities", NSHomeDirectory() + "/Applications",
    ]

    /// Every .app directly in the usual folders, plus one level of vendor
    /// folders (/Applications/Adobe Photoshop 2026/…).
    static func bundles() -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        for root in roots {
            guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for entry in entries where !entry.hasPrefix(".") {
                let url = URL(fileURLWithPath: root).appendingPathComponent(entry)
                if entry.hasSuffix(".app") {
                    found.append(url)
                } else if entry != "Utilities", let inner = try? fm.contentsOfDirectory(atPath: url.path) {
                    found += inner.filter { $0.hasSuffix(".app") }.map { url.appendingPathComponent($0) }
                }
            }
        }
        return found
    }

    /// Bundle ids of the installed apps and of the helpers, extensions and
    /// login items inside them.
    static func bundleIDs() -> Set<String> {
        var ids = Set<String>()
        let fm = FileManager.default
        for app in bundles() {
            if let id = Bundle(url: app)?.bundleIdentifier { ids.insert(id) }
            let contents = app.appendingPathComponent("Contents")
            for sub in ["Library/LoginItems", "Helpers", "XPCServices", "PlugIns", "Library/LaunchServices", "Frameworks"] {
                let dir = contents.appendingPathComponent(sub)
                for entry in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
                    if let id = Bundle(url: dir.appendingPathComponent(entry))?.bundleIdentifier { ids.insert(id) }
                }
            }
        }
        return ids
    }

    /// Team IDs that signed the installed apps.
    static func teams() -> Set<String> {
        Set(bundles().compactMap(teamID))
    }

    static func teamID(of url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

// MARK: - Login items

/// A login item from System Events ("Abrir ao iniciar" in older macOS and
/// apps that still add themselves the old way).
struct LoginItem: Hashable {
    let name: String
    let path: String

    /// The item opens something that is no longer there.
    var isGhost: Bool { path.isEmpty || !FileManager.default.fileExists(atPath: path) }

    func points(into appPath: String) -> Bool {
        path == appPath || path.hasPrefix(appPath.hasSuffix("/") ? appPath : appPath + "/")
    }
}

enum LoginItems {
    /// Reads the login items through System Events. The first time, macOS
    /// asks whether Space Clean may control System Events; without that
    /// permission the list is empty.
    static func list() -> [LoginItem] {
        let script = """
        tell application "System Events"
            set out to ""
            repeat with li in login items
                set out to out & (name of li) & tab & (path of li) & linefeed
            end repeat
            return out
        end tell
        """
        guard let output = osascript(script) else { return [] }
        return output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = parts.first, !name.isEmpty else { return nil }
            let path = parts.count > 1 ? String(parts[1]) : ""
            return LoginItem(name: String(name), path: path == "missing value" ? "" : path)
        }
    }

    static func remove(named name: String) -> Bool {
        let quoted = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return osascript("tell application \"System Events\" to delete login item \"\(quoted)\"") != nil
    }

    private static func osascript(_ source: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

enum LaunchAgents {
    /// Unloads a user launch agent before its plist goes to the Trash.
    static func bootout(plist: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootout", "gui/\(getuid())", plist]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    /// The program a launch agent runs (Program or ProgramArguments[0]).
    static func program(of plist: String) -> String? {
        guard let data = FileManager.default.contents(atPath: plist),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        if let program = dict["Program"] as? String { return program }
        return (dict["ProgramArguments"] as? [String])?.first
    }
}

// MARK: - Operations log

/// Space Clean's operations log, the one `sc history` reads.
enum OperationsLog {
    static func url(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Logs/spaceclean/operations.log")
    }

    /// A row in deletions.log, the file `sc history` lists removals from:
    /// `<iso time>\t<mode>\t<size_kb>\t<status>\t<path>`.
    static func deletion(_ path: String, home: String = NSHomeDirectory()) {
        let file = URL(fileURLWithPath: home).appendingPathComponent("Library/Logs/spaceclean/deletions.log")
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        // Control characters would start a new record; write them escaped.
        let safe = path.unicodeScalars.map { $0.value < 0x20 ? String(format: "\\x%02X", $0.value) : String($0) }.joined()
        writeLine("\(formatter.string(from: Date()))\ttrash\tunknown\tok\t\(safe)\n", to: file)
    }

    private static func writeLine(_ line: String, to file: URL) {
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: file)
        }
    }

    static func append(_ action: String, _ path: String, _ detail: String, home: String = NSHomeDirectory()) {
        let file = url(home: home)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        writeLine("[\(formatter.string(from: Date()))] [app] \(action) \(path) (\(detail))\n", to: file)
    }
}

/// Where the app's own Trash moves went, so the History screen can put an
/// item back exactly (the Trash renames a name that is already there).
enum TrashIndex {
    static func file(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Space Clean/trash-index.json")
    }

    static func load(home: String = NSHomeDirectory()) -> [String: String] {
        guard let data = try? Data(contentsOf: file(home: home)),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }

    static func record(original: String, trashed: String, home: String = NSHomeDirectory()) {
        var map = load(home: home)
        map[original] = trashed
        // Keep the index small: only entries still in the Trash.
        map = map.filter { FileManager.default.fileExists(atPath: $0.value) }
        let url = file(home: home)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(map).write(to: url)
    }

    static func forget(original: String, home: String = NSHomeDirectory()) {
        var map = load(home: home)
        map.removeValue(forKey: original)
        try? JSONEncoder().encode(map).write(to: file(home: home))
    }
}
