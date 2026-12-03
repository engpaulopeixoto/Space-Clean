import SwiftUI

@main
struct SpaceCleanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var engine = SCEngine()
    @State private var permissions = Permissions()
    @State private var toggles = SystemToggles()

    init() {
        // `SpaceClean --export-icon <file.png>` renders the app icon and quits;
        // build_app.sh uses it so the icon has one source, the drawing code.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--export-icon"), i + 1 < args.count {
            exit(AppIconView.exportPNG(to: URL(fileURLWithPath: args[i + 1])) ? 0 : 1)
        }
    }

    var body: some Scene {
        WindowGroup("Space-Clean", id: "main") {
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
            Image(nsImage: MenuBarIcon.image)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Started with `swift run`, the process is not an app bundle yet, so it has to
/// ask macOS for a Dock icon and keyboard focus itself.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // Run outside an app bundle (swift run) there is no .icns to show.
        if Bundle.main.bundleIdentifier == nil, let icon = AppIconView.image() {
            NSApp.applicationIconImage = icon
        }
        NSApp.activate(ignoringOtherApps: true)
        WindowSnapshot.scheduleIfRequested()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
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
