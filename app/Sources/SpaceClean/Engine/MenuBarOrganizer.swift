import AppKit
import Observation

/// Hides menu bar icons the user chooses, behind a separator.
///
/// Two status items of our own do the work: an arrow that shows or hides,
/// and a thin separator to its left. Icons the user ⌘-drags to the left of
/// the separator are hidden by stretching the separator until it pushes them
/// off the left end of the menu bar; shrinking it brings them back. macOS
/// keeps each item's position under its autosave name, so the order the user
/// sets survives a restart. Nothing outside this app is touched.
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
    @ObservationIgnored private let defaults = UserDefaults.standard

    private static let enabledKey = "menuBarOrganizer.enabled"
    private static let autoKey = "menuBarOrganizer.autoCollapse"
    private static let collapsedKey = "menuBarOrganizer.collapsed"
    /// Wide enough to push every icon left of the separator off any screen.
    private static let collapsedLength: CGFloat = 10_000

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
            install()
        } else {
            expand()
            // Hidden, not removed: removing would drop the saved positions.
            arrow?.isVisible = false
            separator?.isVisible = false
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
        guard enabled, let separator else { return }
        guard separatorIsLeftOfArrow() else {
            misplaced = true
            NSSound.beep()
            return
        }
        misplaced = false
        autoTask?.cancel()
        separator.length = Self.collapsedLength
        separator.button?.image = nil
        collapsed = true
        defaults.set(true, forKey: Self.collapsedKey)
        refreshArrow()
    }

    func expand() {
        guard let separator else { return }
        separator.length = NSStatusItem.variableLength
        separator.button?.image = Self.separatorImage
        collapsed = false
        defaults.set(false, forKey: Self.collapsedKey)
        refreshArrow()
        if autoCollapse { scheduleAutoCollapse() }
    }

    // MARK: Status items

    private func install() {
        if arrow == nil {
            // Created first, so macOS places it right of the separator.
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "SpaceClean.MenuBarArrow"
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
            item.autosaveName = "SpaceClean.MenuBarSeparator"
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
        let offItem = NSMenuItem(title: "Desligar o organizador", action: #selector(menuOff), keyEquivalent: "")
        for item in [toggleItem, autoItem, offItem] { item.target = self }
        menu.items = [toggleItem, autoItem, .separator(), offItem]
        // Shown from the item itself, then detached so left clicks keep toggling.
        arrow?.menu = menu
        arrow?.button?.performClick(nil)
        arrow?.menu = nil
    }

    @objc private func menuToggle() { toggle() }
    @objc private func menuAuto() { setAutoCollapse(!autoCollapse) }
    @objc private func menuOff() { setEnabled(false) }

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
