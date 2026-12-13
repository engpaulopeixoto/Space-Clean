import AppKit
import Foundation

/// The one-time administrator authorization.
///
/// The app installs, once and with one macOS administrator prompt, a small
/// root-owned runner and a sudoers rule that lets this user run that runner,
/// and nothing else, without a password. The CLI then sends its privileged
/// steps to the runner (lib/priv/shim), and the runner refuses anything Space
/// Clean does not do. It lasts across restarts until removed in Ajustes.
enum PrivilegedRunner {
    static let installedPath = "/Library/Application Support/SpaceClean/spaceclean-priv"
    static let sudoersPath = "/etc/sudoers.d/spaceclean-priv"

    enum Status: Equatable {
        case notInstalled
        /// Installed, but a different version from the one in this app.
        case outdated
        case ready
    }

    /// The runner and installer shipped with this app: in the bundle's
    /// Resources, or in the repository for development (debug) builds only,
    /// so a release build never runs a file from the source tree it was
    /// built in.
    static func bundledFile(_ name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: nil) {
            return url
        }
        #if DEBUG
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Engine
            .deletingLastPathComponent() // SpaceClean
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // app
            .deletingLastPathComponent() // repository
        let url = repoRoot.appendingPathComponent("lib/priv/\(name)")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
        #else
        return nil
        #endif
    }

    /// The folder holding the `sudo` shim that sends the CLI's privileged
    /// steps to the runner. The app puts it first on the CLI's PATH, so a CLI
    /// installed before the runner existed uses it too.
    static func shimDirectory() -> String? {
        if let resources = Bundle.main.resourceURL?.appendingPathComponent("priv-shim"),
           FileManager.default.isExecutableFile(atPath: resources.appendingPathComponent("sudo").path) {
            return resources.path
        }
        guard let runner = bundledFile("spaceclean-priv") else { return nil }
        let shim = runner.deletingLastPathComponent().appendingPathComponent("shim")
        return FileManager.default.isExecutableFile(atPath: shim.appendingPathComponent("sudo").path) ? shim.path : nil
    }

    static func status() -> Status {
        let fm = FileManager.default
        guard fm.fileExists(atPath: installedPath), fm.fileExists(atPath: sudoersPath) else {
            return .notInstalled
        }
        if let bundled = bundledFile("spaceclean-priv"),
           let mine = try? Data(contentsOf: bundled),
           let theirs = try? Data(contentsOf: URL(fileURLWithPath: installedPath)),
           mine != theirs {
            return .outdated
        }
        return ping() ? .ready : .notInstalled
    }

    /// True when sudo lets this user run the runner without a password.
    static func ping() -> Bool {
        run("/usr/bin/sudo", ["-n", installedPath, "--ping"]) == 0
    }

    /// Installs the runner and its sudoers rule behind the macOS administrator
    /// prompt. Returns nil on success, or what went wrong.
    static func install() -> String? {
        guard let runner = bundledFile("spaceclean-priv"),
              let installer = bundledFile("install-priv.sh") else {
            return "Os arquivos de autorização não estão neste app."
        }
        // As root: copy both files into a folder only root can write, check
        // the copies against the hashes compiled into this app, and only then
        // run the copied installer on the copied runner. A file in the bundle
        // changed after the build (the bundle is writable by its owner) is
        // refused instead of being run as root.
        func sha(_ copy: String) -> String {
            "$(/usr/bin/shasum -a 256 \"$d/\(copy)\" | /usr/bin/cut -c1-64)"
        }
        let command = [
            "d=$(/usr/bin/mktemp -d /private/tmp/spaceclean-priv.XXXXXX) || exit 1",
            "trap '/bin/rm -rf \"$d\"' EXIT", // SAFE: root-owned folder made just above
            "/bin/cp -- \(shellQuoted(runner.path)) \"$d/runner\" || exit 1",
            "/bin/cp -- \(shellQuoted(installer.path)) \"$d/installer\" || exit 1",
            "[ \"\(sha("runner"))\" = \(PrivFiles.runnerSHA256) ] "
                + "&& [ \"\(sha("installer"))\" = \(PrivFiles.installerSHA256) ] "
                + "|| { echo 'Os arquivos de autorização deste app foram alterados. Reinstale o Space Clean.' >&2; exit 1; }",
            "/bin/bash \"$d/installer\" \(shellQuoted(NSUserName())) \"$d/runner\"",
        ].joined(separator: "; ")
        let source = "do shell script \(appleScriptString(command)) with prompt "
            + appleScriptString("O Space Clean quer sua autorização uma única vez para limpar arquivos do sistema.")
            + " with administrator privileges"
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            return "Não foi possível pedir a autorização."
        }
        script.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? Int) == -128 {
                return "Autorização cancelada."
            }
            return (error[NSAppleScript.errorMessage] as? String) ?? "A autorização falhou."
        }
        return ping() ? nil : "A autorização foi instalada, mas o macOS não a aceitou."
    }

    /// Removes the runner and its rule. The runner removes itself, so this
    /// needs no password.
    @discardableResult
    static func uninstall() -> Bool {
        guard FileManager.default.fileExists(atPath: installedPath) else { return true }
        return run("/usr/bin/sudo", ["-n", installedPath, "--uninstall"]) == 0
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptString(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
