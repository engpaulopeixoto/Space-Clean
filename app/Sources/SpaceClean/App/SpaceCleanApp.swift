import SwiftUI

@main
struct SpaceCleanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var engine = SCEngine()
    @State private var permissions = Permissions()
    @State private var toggles = SystemToggles()

    init() {
        Prefs.registerDefaults()
        // `SpaceClean --export-icon <file.png>` renders the app icon and quits;
        // build_app.sh uses it so the icon has one source, the drawing code.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--export-icon"), i + 1 < args.count {
            exit(AppIconView.exportPNG(to: URL(fileURLWithPath: args[i + 1])) ? 0 : 1)
        }
        // `--export-icon-layers <folder>`: the Liquid Glass icon's layers.
        if let i = args.firstIndex(of: "--export-icon-layers"), i + 1 < args.count {
            exit(AppIconView.exportLayers(to: URL(fileURLWithPath: args[i + 1])) ? 0 : 1)
        }
    }

    var body: some Scene {
        WindowGroup("Space Clean", id: "main") {
            Group {
                // Development: SPACECLEAN_SECTION=menubar shows the menu bar
                // panel in a window, so it can be captured with SPACECLEAN_SNAPSHOT.
                if ProcessInfo.processInfo.environment["SPACECLEAN_SECTION"] == "menubar" {
                    MenuBarPanel().fixedSize()
                } else {
                    ContentView().frame(minWidth: 1040, minHeight: 680)
                }
            }
            .environment(engine)
            .environment(permissions)
            .environment(toggles)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        // Live status in the menu bar; the app stays there when the window closes.
        MenuBarExtra {
            MenuBarPanel()
                .environment(engine)
                .environment(permissions)
                .environment(toggles)
        } label: {
            MenuBarLabel()
                .environment(engine)
        }
        .menuBarExtraStyle(.window)

        // Ajustes do Space Clean (⌘,).
        Settings {
            SettingsView()
                .environment(engine)
        }
    }
}

/// The menu bar icon. It exists for the app's whole life, so it is where the
/// background services get the engine and a way to open the window.
private struct MenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(SCEngine.self) private var engine

    var body: some View {
        Image(nsImage: MenuBarIcon.image)
            .onAppear {
                WindowOpener.openMain = { openWindow(id: "main") }
                AppServices.start(engine: engine)
            }
    }
}

/// Everything that runs in the background while the app is open (in the
/// window or only in the menu bar), each behind its own switch in Ajustes.
@MainActor
enum AppServices {
    private static var started = false

    static func start(engine: SCEngine) {
        guard !started, ProcessInfo.processInfo.environment["SPACECLEAN_SNAPSHOT"] == nil else { return }
        started = true
        Notifier.shared.setUp()
        AppWatcher.shared.start()
        DiskWatch.shared.start()
        CleanSchedule.shared.start(engine: engine)
        AppVersionCheck.shared.startDaily()
    }
}

/// Started with `swift run`, the process is not an app bundle yet, so it has to
/// ask macOS for a Dock icon and keyboard focus itself.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Opened by macOS at login (the "Abrir ao iniciar" switch): start in the
    /// menu bar only, with no window and no Dock icon.
    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedAtLogin = MainActor.assumeIsolated { LaunchContext.current() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppAppearance.apply()
        // Run outside an app bundle (swift run) there is no .icns to show.
        if Bundle.main.bundleIdentifier == nil, let icon = AppIconView.image() {
            NSApp.applicationIconImage = icon
        }
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow, Self.isMainWindow(window) else { return }
            MainActor.assumeIsolated { NSApp.setActivationPolicy(.regular) }
        }
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            guard let closing = note.object as? NSWindow, Self.isMainWindow(closing) else { return }
            MainActor.assumeIsolated {
                let others = NSApp.windows.filter { $0 !== closing && $0.isVisible && Self.isMainWindow($0) }
                // Last window gone: leave the Dock, stay in the menu bar.
                if others.isEmpty { NSApp.setActivationPolicy(.accessory) }
            }
        }

        if launchedAtLogin {
            NSApp.setActivationPolicy(.accessory)
            // SwiftUI opens the window right after launch, and macOS may bring
            // back a window saved at logout a moment later: close every main
            // window that shows up in the first seconds.
            Self.closeMainWindows(remainingChecks: 12)
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        WindowSnapshot.scheduleIfRequested()
    }

    /// Closes the main windows now and checks again every half second.
    private static func closeMainWindows(remainingChecks: Int) {
        DispatchQueue.main.async {
            guard !WindowOpener.userAsked else { return }
            let windows = NSApp.windows.filter { isMainWindow($0) && $0.isVisible }
            windows.forEach { $0.close() }
            if !windows.isEmpty, ProcessInfo.processInfo.environment["SPACECLEAN_START_HIDDEN"] == "1" {
                FileHandle.standardError.write(Data("start-hidden: closed \(windows.count) of \(NSApp.windows.map { $0.identifier?.rawValue ?? "-" })\n".utf8))
            }
            guard remainingChecks > 1 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                closeMainWindows(remainingChecks: remainingChecks - 1)
            }
        }
    }

    /// The app's own window, not the menu bar panel or a sheet.
    nonisolated static func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix("main") == true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Clicking the Dock icon with no window open brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowOpener.userAsked = true
        return true
    }
}

/// Development aid: SPACECLEAN_SNAPSHOT=/path/shot.png saves a picture of the
/// app's own window a few seconds after launch (no screen-recording permission
/// is needed for an app's own window). SPACECLEAN_SNAPSHOT_QUIT=1 then quits.
enum WindowSnapshot {
    static func scheduleIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SPACECLEAN_SNAPSHOT"], !path.isEmpty else { return }
        let delay = Double(env["SPACECLEAN_SNAPSHOT_DELAY"] ?? "") ?? 4
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            save(to: URL(fileURLWithPath: path))
            if env["SPACECLEAN_SNAPSHOT_QUIT"] == "1" { NSApp.terminate(nil) }
        }
    }

    static func save(to url: URL) {
        guard let window = NSApp.windows.first(where: { $0.isVisible }),
              let view = window.contentView?.superview ?? window.contentView
        else {
            FileHandle.standardError.write(Data("snapshot: no visible window\n".utf8))
            return
        }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        let subviews = window.contentView?.subviews.map { "\(type(of: $0)) \($0.frame)" } ?? []
        let info = "snapshot: window=\(window.frame) layout=\(window.contentLayoutRect) subviews=\(subviews)\n"
        FileHandle.standardError.write(Data(info.utf8))
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
