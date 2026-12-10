import AppKit
import Foundation
import os
import ServiceManagement

/// Decides whether this launch came from the "Abrir ao iniciar" login item, in
/// which case the app starts in the menu bar only.
///
/// The login Apple event (`keyAELaunchedAsLogInItem`) is the documented signal,
/// but macOS does not always send it for an `SMAppService.mainApp` login item:
/// on macOS 27 the app came up at login with its window open. So a launch also
/// counts as a login launch when the login item is on and the app started soon
/// after the console session began.
enum LaunchContext {
    /// How long after the console login a launch still counts as the login
    /// item's. Login items can start late on a busy Mac, so this is generous;
    /// it only applies while the login item is turned on.
    static let loginGrace: TimeInterval = 180

    private static let log = Logger(subsystem: "com.engpaulopeixoto.spaceclean", category: "launch")

    /// Pure decision, kept apart so it can be tested.
    static func isLoginLaunch(appleEventSaysLogin: Bool,
                              loginItemEnabled: Bool,
                              secondsSinceConsoleLogin: TimeInterval?) -> Bool {
        if appleEventSaysLogin { return true }
        guard loginItemEnabled, let seconds = secondsSinceConsoleLogin else { return false }
        return seconds >= -5 && seconds <= loginGrace
    }

    /// Reads the signals for the launch in progress. Call it from
    /// `applicationWillFinishLaunching`, while the open Apple event is current.
    @MainActor
    static func current() -> Bool {
        if ProcessInfo.processInfo.environment["SPACECLEAN_START_HIDDEN"] == "1" { return true }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let prop = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        let appleEventSaysLogin = prop == keyAELaunchedAsLogInItem
        let enabled = Bundle.main.bundleIdentifier != nil && SMAppService.mainApp.status == .enabled
        let since = consoleLoginDate().map { Date().timeIntervalSince($0) }
        let result = isLoginLaunch(appleEventSaysLogin: appleEventSaysLogin,
                                   loginItemEnabled: enabled,
                                   secondsSinceConsoleLogin: since)
        log.notice("""
            launch: loginEvent=\(appleEventSaysLogin, privacy: .public) \
            loginItem=\(enabled, privacy: .public) \
            sinceLogin=\(since.map { String(Int($0)) } ?? "-", privacy: .public) \
            hidden=\(result, privacy: .public)
            """)
        return result
    }

    /// When the current user's console session started (the latest login
    /// record for the console in utmpx), or nil if there is none.
    static func consoleLoginDate() -> Date? {
        let user = NSUserName()
        var latest: Date?
        setutxent()
        defer { endutxent() }
        while let entry = getutxent() {
            let record = entry.pointee
            guard record.ut_type == USER_PROCESS else { continue }
            let line = withUnsafeBytes(of: record.ut_line) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let name = withUnsafeBytes(of: record.ut_user) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard line == "console", name == user else { continue }
            let date = Date(timeIntervalSince1970: TimeInterval(record.ut_tv.tv_sec))
            if latest.map({ date > $0 }) ?? true { latest = date }
        }
        return latest
    }
}
