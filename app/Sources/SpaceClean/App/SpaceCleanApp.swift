import SwiftUI

@main
struct SpaceCleanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var engine = SCEngine()

    var body: some Scene {
        WindowGroup("Space-Clean") {
            ContentView()
                .environment(engine)
                .frame(minWidth: 900, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

/// Started with `swift run`, the process is not an app bundle yet, so it has to
/// ask macOS for a Dock icon and keyboard focus itself.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        WindowSnapshot.scheduleIfRequested()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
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
