import AppKit
import Observation

/// Hides menu bar icons the user chooses, behind a separator.
///
/// Two status items of our own do the work: an arrow that shows or hides,
/// and a thin separator to its left. The arrow starts next to the clock and
/// system icons, so it stays visible. Icons left of the separator are hidden
/// by stretching the separator over the space they use, up to the notch (or
/// the app menus on a screen without one); macOS then has no room for them.
/// The stretch must fit exactly: macOS ignores a status item longer than the
/// free space, so the width is measured on screen each time. Shrinking the
/// separator brings the icons back. Nothing outside this app is touched.
@MainActor
@Observable
final class MenuBarOrganizer: NSObject {
    static let shared = MenuBarOrganizer()

    private(set) var enabled: Bool
    private(set) var collapsed = false
    private(set) var autoCollapse: Bool
    /// The separator was found to the right of the arrow, so collapsing would
    /// hide the arrow too; the user has to put it back on the left first.
    private(set) var misplaced = false

    static let autoCollapseDelay: Duration = .seconds(10)

    @ObservationIgnored private var arrow: NSStatusItem?
    @ObservationIgnored private var separator: NSStatusItem?
    @ObservationIgnored private var autoTask: Task<Void, Never>?
    @ObservationIgnored private var fitTask: Task<Void, Never>?
    /// The separator's frame at rest (not stretched), on screen.
    @ObservationIgnored private var restEdge: CGFloat?
    @ObservationIgnored private var restMinX: CGFloat?
    private static let fitKey = "menuBarOrganizer.fitWidths"
    /// macOS keeps some room free next to the notch; measured at about 40 points.
    private static let fitMargin: CGFloat = 40
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let defaults = UserDefaults.standard

    private static let enabledKey = "menuBarOrganizer.enabled"
    private static let autoKey = "menuBarOrganizer.autoCollapse"
    private static let collapsedKey = "menuBarOrganizer.collapsed"
    /// Bumped to place the items afresh. macOS remembers where an item with a
    /// given autosave name last stood and ignores a new preferred position
    /// for it, so a reset needs names it has never seen.
    private static let generationKey = "menuBarOrganizer.generation"
    /// Generation 1 is the first with the arrow placed next to the system icons.
    private static let firstPlacedGeneration = 1
    private var generation: Int { defaults.integer(forKey: Self.generationKey) }
    private var arrowName: String { Self.names(generation).arrow }
    private var separatorName: String { Self.names(generation).separator }

    private static func names(_ generation: Int) -> (arrow: String, separator: String) {
        let suffix = generation > 0 ? ".\(generation)" : ""
        return ("SpaceClean.MenuBarArrow" + suffix, "SpaceClean.MenuBarSeparator" + suffix)
    }

    override private init() {
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        autoCollapse = UserDefaults.standard.bool(forKey: Self.autoKey)
        super.init()
    }

    /// Called once at launch: brings the items back if the feature was on,
    /// and hides the icons again if they were hidden when the app quit.
    func restore() {
        guard enabled else { return }
        install()
        if defaults.bool(forKey: Self.collapsedKey) {
            // Give macOS a moment to place the items before checking their order.
            Task {
                try? await Task.sleep(for: .milliseconds(800))
                collapse()
            }
        }
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        defaults.set(on, forKey: Self.enabledKey)
        if on {
            // macOS drops the saved positions of hidden items and then places
            // them wherever it likes (often left of every icon, with nothing
            // to hide), so turning on always starts next to the system icons.
            resetPositions()
        } else {
            expand()
            for item in [arrow, separator].compactMap({ $0 }) { NSStatusBar.system.removeStatusItem(item) }
            arrow = nil
            separator = nil
        }
    }

    func setAutoCollapse(_ on: Bool) {
        autoCollapse = on
        defaults.set(on, forKey: Self.autoKey)
        if on, !collapsed { scheduleAutoCollapse() } else { autoTask?.cancel() }
    }

    func toggle() {
        collapsed ? expand() : collapse()
    }

    func collapse() {
        guard enabled, separator != nil else { return }
        guard separatorIsLeftOfArrow() else {
            // The arrow would hide itself: put both back in their places.
            resetPositions()
            misplaced = true
            NSSound.beep()
            return
        }
        misplaced = false
        autoTask?.cancel()
        // Where the separator rests, read before it is stretched.
        if let separator, separator.length == NSStatusItem.variableLength,
           let frame = separator.button?.window?.frame {
            restEdge = frame.maxX
            restMinX = frame.minX
        }
        collapsed = true
        defaults.set(true, forKey: Self.collapsedKey)
        refreshArrow()
        applyFit()
    }

    func expand() {
        fitTask?.cancel()
        guard let separator else { return }
        separator.length = NSStatusItem.variableLength
        separator.button?.image = Self.separatorImage
        collapsed = false
        defaults.set(false, forKey: Self.collapsedKey)
        refreshArrow()
        if autoCollapse { scheduleAutoCollapse() }
    }

    /// Stretches the separator over the free room to its left. On a screen
    /// with a notch that room ends at the notch; elsewhere it ends at the app
    /// menus. macOS ignores a width that does not fit, and every try that
    /// does not fit shows the hidden icons for a moment, so the first try is
    /// a little short of the room, failures step down, and the width that
    /// fit is remembered and used straight away next time.
    private func applyFit() {
        fitTask?.cancel()
        guard let separator, let restEdge, let restMinX,
              let screen = separator.button?.window?.screen ?? NSScreen.main
        else { return }
        let leftLimit = screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX
        let key = fitKey(screen)
        var widths = defaults.dictionary(forKey: Self.fitKey) as? [String: Double] ?? [:]
        var length = widths[key].map { CGFloat($0) } ?? (restMinX - leftLimit - Self.fitMargin).rounded(.down)
        guard length > 20 else { return }
        separator.button?.image = nil
        separator.length = length
        fitTask = Task { [weak self] in
            for _ in 0 ..< 20 {
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, !Task.isCancelled, self.collapsed else { return }
                if self.separatorFits(restEdge: restEdge) {
                    if widths[key] != Double(length) {
                        widths[key] = Double(length)
                        self.defaults.set(widths, forKey: Self.fitKey)
                    }
                    return
                }
                length = (length - max(16, length * 0.12)).rounded(.down)
                guard length > 20 else { return }
                separator.length = length
            }
        }
    }

    /// macOS laid the stretched separator out: its right edge stayed where
    /// it rests and it is as wide as asked.
    private func separatorFits(restEdge: CGFloat) -> Bool {
        guard let separator, let frame = separator.button?.window?.frame else { return false }
        return abs(frame.maxX - restEdge) < 3 && frame.width >= separator.length - 1
    }

    /// The free room depends on the screen and where the separator rests; on
    /// a screen without a notch it also depends on the active app's menus.
    private func fitKey(_ screen: NSScreen) -> String {
        var key = "\(Int(screen.frame.width))x\(Int(screen.frame.height))@\(Int(restMinX ?? 0))"
        if screen.auxiliaryTopRightArea == nil {
            key += "/" + (NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")
        }
        return key
    }

    /// Called when the active app or the screens change: keep the width while
    /// it still fits, so the hidden icons do not flash back.
    fileprivate func refit() {
        guard collapsed, let restEdge else { return }
        if !separatorFits(restEdge: restEdge) { applyFit() }
    }

    private func install() {
        // Items from before the arrow was placed by the system icons: start over.
        if generation < Self.firstPlacedGeneration { bumpGeneration() }
        // First time: the arrow right next to the system icons, the separator
        // just left of it (positions count in points from the right edge; 0
        // means none). macOS keeps them updated when the user drags the items.
        for (name, position) in [(arrowName, 1.0), (separatorName, 2.0)] {
            let key = "NSStatusItem Preferred Position \(name)"
            if defaults.object(forKey: key) == nil { defaults.set(position, forKey: key) }
        }
        if observers.isEmpty {
            // The free room changes with the active app's menus and the screens.
            let refit: @Sendable (Notification) -> Void = { _ in
                Task { @MainActor in
                    let organizer = MenuBarOrganizer.shared
                    organizer.refit()
                }
            }
            observers = [
                NSWorkspace.shared.notificationCenter.addObserver(
                    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main, using: refit),
                NotificationCenter.default.addObserver(
                    forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: refit),
            ]
        }
        if arrow == nil {
            // Created first, so macOS places it right of the separator.
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = arrowName
            item.behavior = []
            if let button = item.button {
                button.target = self
                button.action = #selector(arrowClicked(_:))
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                button.toolTip = "Mostrar ou ocultar ícones (clique direito: opções)"
            }
            arrow = item
        }
        if separator == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = separatorName
            item.behavior = []
            item.button?.image = Self.separatorImage
            item.button?.toolTip = "Ícones à esquerda desta barra ficam ocultos"
            item.button?.appearsDisabled = false
            separator = item
        }
        arrow?.isVisible = true
        separator?.isVisible = true
        refreshArrow()
    }

    /// Puts the arrow back next to the system icons and the separator left of
    /// it, by recreating both items at their starting positions.
    func resetPositions() {
        fitTask?.cancel()
        for item in [arrow, separator].compactMap({ $0 }) { NSStatusBar.system.removeStatusItem(item) }
        arrow = nil
        separator = nil
        restEdge = nil
        restMinX = nil
        collapsed = false
        defaults.set(false, forKey: Self.collapsedKey)
        bumpGeneration()
        if enabled { install() }
    }

    /// Moves to new autosave names and drops what macOS saved for the old ones.
    private func bumpGeneration() {
        let old = Self.names(generation)
        for name in [old.arrow, old.separator] {
            for prefix in ["NSStatusItem Preferred Position", "NSStatusItem Visible", "NSStatusItem VisibleCC"] {
                defaults.removeObject(forKey: "\(prefix) \(name)")
            }
        }
        defaults.set(generation + 1, forKey: Self.generationKey)
    }

    private func refreshArrow() {
        let name = collapsed ? "chevron.compact.left" : "chevron.compact.right"
        let label = collapsed ? "Mostrar ícones ocultos" : "Ocultar ícones"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: label)
        image?.isTemplate = true
        arrow?.button?.image = image
    }

    /// Screen order of our two items. Unknown (no window yet) counts as fine:
    /// macOS creates the separator to the left of the arrow.
    private func separatorIsLeftOfArrow() -> Bool {
        guard let left = separator?.button?.window?.frame.minX,
              let right = arrow?.button?.window?.frame.minX
        else { return true }
        return left < right
    }

    private func scheduleAutoCollapse() {
        autoTask?.cancel()
        autoTask = Task { [weak self] in
            try? await Task.sleep(for: Self.autoCollapseDelay)
            guard !Task.isCancelled else { return }
            self?.collapse()
        }
    }

    @objc private func arrowClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            toggle()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        let toggleItem = NSMenuItem(
            title: collapsed ? "Mostrar ícones ocultos" : "Ocultar ícones",
            action: #selector(menuToggle), keyEquivalent: ""
        )
        let autoItem = NSMenuItem(title: "Ocultar sozinho após 10 segundos", action: #selector(menuAuto), keyEquivalent: "")
        autoItem.state = autoCollapse ? .on : .off
        let resetItem = NSMenuItem(title: "Repor a seta e o separador", action: #selector(menuReset), keyEquivalent: "")
        let offItem = NSMenuItem(title: "Desligar o organizador", action: #selector(menuOff), keyEquivalent: "")
        for item in [toggleItem, autoItem, resetItem, offItem] { item.target = self }
        menu.items = [toggleItem, autoItem, .separator(), resetItem, offItem]
        // Shown from the item itself, then detached so left clicks keep toggling.
        arrow?.menu = menu
        arrow?.button?.performClick(nil)
        arrow?.menu = nil
    }

    @objc private func menuToggle() { toggle() }
    @objc private func menuAuto() { setAutoCollapse(!autoCollapse) }
    @objc private func menuOff() { setEnabled(false) }
    @objc private func menuReset() { resetPositions() }

    /// A short rounded bar, drawn as a template so it follows the menu bar's color.
    private static let separatorImage: NSImage = {
        let image = NSImage(size: NSSize(width: 8, height: 16), flipped: false) { rect in
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: NSRect(x: rect.midX - 1, y: 2, width: 2, height: 12), xRadius: 1, yRadius: 1).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Separador do Space-Clean"
        return image
    }()

    /// Development aid: where our two items sit on screen.
    func debugDescription() -> String {
        let s = separator?.button?.window?.frame ?? .zero
        let a = arrow?.button?.window?.frame ?? .zero
        return "organizer: enabled=\(enabled) collapsed=\(collapsed) separator=\(s) arrow=\(a) length=\(separator?.length ?? 0)"
    }
}
