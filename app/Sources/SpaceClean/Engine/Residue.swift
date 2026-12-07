import AppKit
import Foundation

/// A file or folder a removed app left behind, found by the check the app
/// runs after `sc uninstall` finishes.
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
    }

    let path: String
    let kind: Kind
    let appName: String
    var id: String { path }

    /// What the app may move to the Trash itself, without an administrator.
    var trashable: Bool { kind != .system }
    /// Starts selected in the residue list.
    var preselected: Bool { kind == .ownID }

    var note: String {
        switch kind {
        case .ownID: "do \(appName)"
        case .shared: "compartilhado: outro app do mesmo fabricante pode usar"
        case .byName: "pelo nome: confira antes de remover"
        case .system: "do sistema: precisa de administrador"
        }
    }
}

/// Looks for what a removed app left behind. Exact paths only: the bundle id
/// as the whole leaf name, or the app's full name for the few folders apps
/// name after themselves. Nothing is searched by prefix or substring.
enum ResidueScanner {
    static func scan(bundleID: String, name: String, home: String = NSHomeDirectory(),
                     systemRoot: String = "") -> [Residue] {
        guard isReverseDNS(bundleID) else { return [] }
        let fm = FileManager.default
        let lib = "\(home)/Library"
        var found: [Residue] = []
        var seen = Set<String>()

        func add(_ path: String, _ kind: Residue.Kind) {
            guard !seen.contains(path), exists(path) else { return }
            seen.insert(path)
            found.append(Residue(path: path, kind: kind, appName: name))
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
        let temp = (NSTemporaryDirectory() as NSString).standardizingPath
        if temp.hasSuffix("/T") {
            let darwin = (temp as NSString).deletingLastPathComponent
            add("\(darwin)/C/\(id)", .ownID)
            add("\(darwin)/T/\(id)", .ownID)
        }

        // App Group containers named exactly <TEAMID>.<id> or group.<id>.
        let groups = "\(lib)/Group Containers"
        for entry in (try? fm.contentsOfDirectory(atPath: groups)) ?? [] {
            if entry == "group.\(id)" || isTeamPrefixed(entry, id: id) {
                add("\(groups)/\(entry)", .shared)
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

    /// Moves the chosen residue to the Trash and records each move in
    /// Space Clean's operations log, as the CLI does.
    static func trash(_ items: [Residue], home: String = NSHomeDirectory())
        -> (moved: [Residue], failed: [(Residue, String)]) {
        var moved: [Residue] = []
        var failed: [(Residue, String)] = []
        for item in items {
            // Never anything outside the user's Library or the Darwin folders.
            guard item.trashable,
                  item.path.hasPrefix("\(home)/Library/") || item.path.hasPrefix("/private/var/folders/") ||
                  item.path.hasPrefix("/var/folders/")
            else {
                failed.append((item, "fora da Biblioteca do usuário"))
                continue
            }
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
                moved.append(item)
                log("REMOVED", item.path, "resíduo do \(item.appName), Lixeira", home: home)
            } catch {
                failed.append((item, error.localizedDescription))
                log("FAILED", item.path, error.localizedDescription, home: home)
            }
        }
        return (moved, failed)
    }

    // MARK: - Helpers

    private static func exists(_ path: String) -> Bool {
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
    private static func isTeamPrefixed(_ entry: String, id: String) -> Bool {
        guard entry.hasSuffix("." + id) else { return false }
        let team = entry.dropLast(id.count + 1)
        return team.count == 10 && team.unicodeScalars.allSatisfy {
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
    private static func isSpecificName(_ name: String) -> Bool {
        let common: Set<String> = [
            "app", "apps", "code", "data", "cache", "caches", "logs", "files", "helper", "update",
            "updater", "settings", "config", "temp", "tmp", "shared", "common", "support", "plugins",
            "google", "microsoft", "apple", "adobe", "mozilla", "electron", "java", "python", "node",
        ]
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.count >= 4 && !common.contains(trimmed.lowercased()) && !trimmed.contains("/")
    }

    private static func log(_ action: String, _ path: String, _ detail: String, home: String) {
        let dir = URL(fileURLWithPath: home).appendingPathComponent("Library/Logs/spaceclean")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("operations.log")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] [app] \(action) \(path) (\(detail))\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: file)
        }
    }
}
