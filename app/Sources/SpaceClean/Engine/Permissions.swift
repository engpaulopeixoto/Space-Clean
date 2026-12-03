import AppKit
import Observation

/// What macOS already lets the app do, so it only asks for what is missing.
@MainActor
@Observable
final class Permissions {
    /// Full Disk Access: lets the app (and the `sc` it starts) read protected
    /// folders such as Mail, Safari and other apps' containers without asking.
    private(set) var fullDiskAccess = Permissions.checkFullDiskAccess()
    /// Touch ID already replaces the password for sudo on this Mac.
    private(set) var touchIDForSudo = Permissions.checkTouchIDForSudo()

    init() {
        // The user grants access in System Settings and comes back: look again.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        fullDiskAccess = Self.checkFullDiskAccess()
        touchIDForSudo = Self.checkTouchIDForSudo()
    }

    func openFullDiskAccessSettings() {
        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    /// The system privacy database can only be opened with Full Disk Access,
    /// so being able to read it is the check (macOS has no API for this).
    nonisolated static func checkFullDiskAccess() -> Bool {
        // Development: SPACECLEAN_NO_FDA=1 shows the app as if access were missing.
        if ProcessInfo.processInfo.environment["SPACECLEAN_NO_FDA"] != nil { return false }
        let probes = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
        ]
        for path in probes {
            if let handle = FileHandle(forReadingAtPath: path) {
                try? handle.close()
                return true
            }
        }
        return false
    }

    /// `sc touchid` adds pam_tid to /etc/pam.d/sudo_local (or /etc/pam.d/sudo
    /// on older systems); both are readable by everyone.
    nonisolated static func checkTouchIDForSudo() -> Bool {
        for path in ["/etc/pam.d/sudo_local", "/etc/pam.d/sudo"] {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let enabled = text.split(separator: "\n").contains { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !trimmed.hasPrefix("#") && trimmed.contains("pam_tid.so")
            }
            if enabled { return true }
        }
        return false
    }
}
