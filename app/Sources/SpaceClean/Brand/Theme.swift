import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }

    /// One color for the dark look and another for the light one, chosen by
    /// the appearance of the window that draws it.
    init(dark: UInt32, light: UInt32, opacity: Double = 1) {
        func ns(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: CGFloat(opacity))
        }
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light)
        })
    }
}

extension ShapeStyle where Self == Color {
    /// Text and line color: white on the night sky, graphite on the light sky.
    static var ink: Color { Theme.ink }
}

/// The six screens, in tab order. They share one calm night sky and one
/// accent, so the color is left to what matters (data, the main action).
enum AppSection: String, CaseIterable, Identifiable {
    case clean, apps, optimize, analyze, status, history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clean: "Limpar"
        case .apps: "Apps"
        case .optimize: "Otimizar"
        case .analyze: "Analisar"
        case .status: "Status"
        case .history: "Histórico"
        }
    }

    /// Top and bottom colors of the window background, the same on every
    /// screen: a near-black graphite with a faint cool cast in the dark look,
    /// a soft cool gray in the light one.
    var backdrop: [Color] { Theme.backdrop }

    /// The one accent: the main button and the selected items.
    var accent: Color { Theme.accent }

    /// SPACECLEAN_SECTION=status (etc.) opens on that screen; a development aid.
    static var initial: AppSection {
        let value = ProcessInfo.processInfo.environment["SPACECLEAN_SECTION"] ?? ""
        if value == "uninstall" { return .apps }
        return AppSection(rawValue: value) ?? .clean
    }
}

/// The palette. Every color has a dark version (the night sky, the app's
/// original look) and a light one, picked by the window's appearance. The
/// light versions are deeper, so they keep their contrast on a light sky.
enum Theme {
    static let accent = Color(dark: 0x5B9BFF, light: 0x2F6FE4)
    static let ink = Color(dark: 0xFFFFFF, light: 0x1B1E26)
    static let good = Color(dark: 0x5FD38D, light: 0x1E9E55)
    static let warn = Color(dark: 0xF5C26B, light: 0xB7791F)
    static let bad = Color(dark: 0xFF7A7A, light: 0xD63B3B)
    static let violet = Color(dark: 0xB78CFF, light: 0x7B4FD6)
    static let sky = Color(dark: 0x7FB8FF, light: 0x2F6FE4)
    static let mist = Color(dark: 0xB9C2E0, light: 0x5A6380)
    static let backdrop = [Color(dark: 0x15171D, light: 0xF4F6FA), Color(dark: 0x0A0B0F, light: 0xE3E7EE)]
}

/// Window background: a quiet gradient, a faint light from above and, at
/// night, a few stars.
struct SpaceBackdrop: View {
    let section: AppSection
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(colors: section.backdrop, startPoint: .top, endPoint: .bottom)
            RadialGradient(
                colors: [.white.opacity(colorScheme == .dark ? 0.045 : 0.7), .clear],
                center: UnitPoint(x: 0.5, y: 0.0),
                startRadius: 0,
                endRadius: 700
            )
            if colorScheme == .dark {
                Starfield(count: 70, brightness: 0.55)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: section)
    }
}

/// Fixed stars (seeded, so they never jump), a few of them twinkling. The
/// still stars are drawn once; only the twinkling ones are redrawn.
struct Starfield: View {
    var count = 150
    /// Scales every star's opacity (1 = as drawn).
    var brightness = 1.0
    @Environment(\.animationsAllowed) private var animationsAllowed

    var body: some View {
        ZStack {
            Canvas { context, size in draw(in: &context, size: size, time: nil) }
            // The twinkle is slow, so 8 frames a second look the same as more.
            TimelineView(.animation(minimumInterval: 1.0 / 8, paused: !animationsAllowed)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in draw(in: &context, size: size, time: t) }
            }
        }
        .allowsHitTesting(false)
    }

    /// With no time, the still stars; with a time, the twinkling ones at that moment.
    private func draw(in context: inout GraphicsContext, size: CGSize, time: Double?) {
        var rng = SeededGenerator(seed: 42)
        for i in 0..<count {
            let x = CGFloat.random(in: 0...1, using: &rng) * size.width
            let y = CGFloat.random(in: 0...1, using: &rng) * size.height
            let r = CGFloat.random(in: 0.35...1.3, using: &rng)
            let base = Double.random(in: 0.12...0.6, using: &rng) * brightness
            let speed = Double.random(in: 0.4...1.4, using: &rng)
            guard (i % 6 == 0) == (time != nil) else { continue }
            let opacity = time.map { base * (0.55 + 0.45 * sin($0 * speed + Double(i))) } ?? base
            let star = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            context.fill(star, with: .color(.white.opacity(opacity)))
        }
    }
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - Planets

enum PlanetStyle {
    /// Blue world with drifting clouds, the logo's planet (Limpar).
    case ocean
    /// Teal-gray cratered moon (Otimizar).
    case moon
    /// Banded amber gas giant (Analisar).
    case gas
    /// Glowing orange star (Status).
    case sun
}

/// A drawn planet whose surface drifts slowly, as if it were turning.
struct PlanetView: View {
    let style: PlanetStyle
    var size: CGFloat = 260
    var ring = false
    var spinning = true
    @Environment(\.animationsAllowed) private var animationsAllowed

    var body: some View {
        // The surface drifts slowly, so 10 frames a second are enough.
        TimelineView(.animation(minimumInterval: 1.0 / 10, paused: !spinning || !animationsAllowed)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, canvas in
                PlanetArt.draw(style, ring: ring, phase: phase, in: &context, side: canvas.width)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

enum PlanetArt {
    static func draw(_ style: PlanetStyle, ring: Bool, phase: Double, in context: inout GraphicsContext, side: CGFloat) {
        let c = CGPoint(x: side / 2, y: side / 2)
        let r = side * (ring ? 0.26 : 0.4)
        let sphere = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        let palette = colors(style)

        // Halo around the planet.
        let glow = Path(ellipseIn: CGRect(x: c.x - r * 1.35, y: c.y - r * 1.35, width: r * 2.7, height: r * 2.7))
        context.fill(glow, with: .radialGradient(
            Gradient(colors: [palette.glow.opacity(style == .sun ? 0.55 : 0.32), .clear]),
            center: c, startRadius: r * 0.9, endRadius: r * 1.35
        ))

        let ringTransform = CGAffineTransform(rotationAngle: -16 * .pi / 180)
            .concatenating(CGAffineTransform(translationX: c.x, y: c.y))
        let ringPath = Path(ellipseIn: CGRect(x: -r * 1.75, y: -r * 0.46, width: r * 3.5, height: r * 0.92))
            .applying(ringTransform)
        let ringStyle = StrokeStyle(lineWidth: r * 0.075, lineCap: .round)
        if ring {
            context.stroke(ringPath, with: .color(.white.opacity(0.75)), style: ringStyle)
        }

        context.drawLayer { layer in
            layer.clip(to: sphere)
            layer.fill(sphere, with: .radialGradient(
                Gradient(colors: palette.base),
                center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.4),
                startRadius: 0, endRadius: r * 1.6
            ))
            drawSurface(style, phase: phase, center: c, radius: r, in: &layer)
            // Night side: darker toward the lower right.
            layer.fill(sphere, with: .radialGradient(
                Gradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .clear, location: 0.45),
                    .init(color: .black.opacity(style == .sun ? 0.25 : 0.6), location: 1),
                ]),
                center: CGPoint(x: c.x - r * 0.4, y: c.y - r * 0.45),
                startRadius: 0, endRadius: r * 2.0
            ))
        }
        context.stroke(sphere, with: .color(.white.opacity(0.10)), lineWidth: 1)

        if ring {
            var front = context
            front.clip(to: Path(CGRect(x: -side, y: 0, width: side * 2, height: side)).applying(ringTransform))
            front.stroke(ringPath, with: .color(.white.opacity(0.9)), style: ringStyle)
        }
    }

    private struct Palette {
        let base: [Color]
        let glow: Color
    }

    private static func colors(_ style: PlanetStyle) -> Palette {
        switch style {
        case .ocean:
            Palette(base: [Color(hex: 0x7CB8FF), Color(hex: 0x2F6FE4), Color(hex: 0x102C7A)], glow: Color(hex: 0x5B9BFF))
        case .moon:
            Palette(base: [Color(hex: 0xD4E4E4), Color(hex: 0x8FA9AB), Color(hex: 0x3C5559)], glow: Color(hex: 0x4FD1C5))
        case .gas:
            Palette(base: [Color(hex: 0xF7DDA8), Color(hex: 0xD9A05A), Color(hex: 0x7A4A22)], glow: Color(hex: 0xF0B260))
        case .sun:
            Palette(base: [Color(hex: 0xFFF1B8), Color(hex: 0xFFB347), Color(hex: 0xE2552B)], glow: Color(hex: 0xFF9A3C))
        }
    }

    /// Horizontal position of a surface feature that drifts and wraps around.
    private static func drift(_ start: Double, _ speed: Double, _ phase: Double) -> Double {
        let span = 3.4
        var v = (start + phase * speed + 1.7).truncatingRemainder(dividingBy: span)
        if v < 0 { v += span }
        return v - 1.7
    }

    private static func blob(_ c: CGPoint, _ r: CGFloat, x: Double, y: Double, w: Double, h: Double) -> Path {
        Path(ellipseIn: CGRect(
            x: c.x + CGFloat(x - w / 2) * r,
            y: c.y + CGFloat(y - h / 2) * r,
            width: CGFloat(w) * r,
            height: CGFloat(h) * r
        ))
    }

    private static func drawSurface(_ style: PlanetStyle, phase: Double, center c: CGPoint, radius r: CGFloat, in layer: inout GraphicsContext) {
        switch style {
        case .ocean:
            var land = layer
            land.addFilter(.blur(radius: r * 0.05))
            let continents: [(Double, Double, Double, Double)] = [
                (-0.6, -0.25, 0.7, 0.45), (-0.35, 0.2, 0.5, 0.6), (0.55, -0.1, 0.6, 0.8), (1.3, 0.35, 0.5, 0.35),
            ]
            for (x, y, w, h) in continents {
                land.fill(blob(c, r, x: drift(x, 0.025, phase), y: y, w: w, h: h), with: .color(Color(hex: 0x4FB38A, opacity: 0.75)))
            }
            var clouds = layer
            clouds.addFilter(.blur(radius: r * 0.04))
            let streaks: [(Double, Double, Double)] = [(-0.9, -0.55, 0.9), (0.2, -0.05, 1.1), (1.0, 0.5, 0.8), (-0.4, 0.7, 0.7)]
            for (x, y, w) in streaks {
                clouds.fill(blob(c, r, x: drift(x, 0.045, phase), y: y, w: w, h: 0.1), with: .color(.white.opacity(0.55)))
            }
        case .moon:
            let craters: [(Double, Double, Double)] = [
                (-0.5, -0.35, 0.28), (0.3, -0.5, 0.16), (0.45, 0.2, 0.34), (-0.25, 0.45, 0.2), (1.2, -0.1, 0.22), (-1.2, 0.2, 0.18),
                (0.05, -0.1, 0.09), (-0.7, 0.15, 0.07), (0.7, -0.35, 0.08), (0.15, 0.65, 0.1), (-1.5, -0.4, 0.12), (1.5, 0.45, 0.1),
            ]
            for (x, y, s) in craters {
                let px = drift(x, 0.02, phase)
                layer.fill(blob(c, r, x: px, y: y, w: s, h: s), with: .color(Color(hex: 0x2E4447, opacity: 0.35)))
                layer.stroke(blob(c, r, x: px + 0.01, y: y + 0.015, w: s, h: s), with: .color(.white.opacity(0.18)), lineWidth: r * 0.012)
            }
        case .gas:
            let bands: [(Double, Double, UInt32, Double)] = [
                (-0.7, 0.12, 0xB9773A, 0.55), (-0.45, 0.08, 0xF4D3A0, 0.6), (-0.15, 0.16, 0xA5612C, 0.5),
                (0.15, 0.1, 0xF0C98C, 0.55), (0.4, 0.14, 0x9A5A2A, 0.5), (0.68, 0.1, 0xE8B97A, 0.5),
            ]
            var soft = layer
            soft.addFilter(.blur(radius: r * 0.03))
            for (y, h, hex, alpha) in bands {
                soft.fill(blob(c, r, x: 0, y: y, w: 2.4, h: h), with: .color(Color(hex: hex, opacity: alpha)))
            }
            soft.fill(blob(c, r, x: drift(0.3, 0.03, phase), y: 0.3, w: 0.32, h: 0.17), with: .color(Color(hex: 0xC4552E, opacity: 0.7)))
        case .sun:
            var flares = layer
            flares.addFilter(.blur(radius: r * 0.08))
            let spots: [(Double, Double, Double)] = [(-0.4, -0.3, 0.5), (0.35, 0.1, 0.6), (-0.1, 0.5, 0.45), (1.1, -0.4, 0.5)]
            for (x, y, s) in spots {
                flares.fill(blob(c, r, x: drift(x, 0.04, phase), y: y, w: s, h: s * 0.8), with: .color(Color(hex: 0xFFF6D0, opacity: 0.55)))
            }
        }
    }
}

// MARK: - Shared building blocks

/// A Liquid Glass panel floating over the night sky. Inside the menu bar
/// panel, which is glass itself, it is a light fill instead.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    @Environment(\.insideGlassPanel) private var insideGlassPanel

    var body: some View {
        // The theme's text color: glass that adapts to its backdrop would
        // otherwise pick a text color of its own.
        let body = content
            .foregroundStyle(.ink)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
        if insideGlassPanel {
            let shape = RoundedRectangle(cornerRadius: GlassRadius.panelTile, style: .continuous)
            body
                .background(.ink.opacity(0.07), in: shape)
                .overlay(shape.strokeBorder(.ink.opacity(0.08), lineWidth: 1))
        } else {
            body.glassSurface(RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous))
        }
    }
}

/// Large glass capsule, the main action of a screen. Prominent, the glass is
/// tinted with the screen's accent (or `tint`); otherwise it is clear glass.
struct PillButtonStyle: ButtonStyle {
    var prominent = true
    var tint: Color?
    @Environment(\.sectionAccent) private var accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : Color.ink)
            .shadow(color: .black.opacity(prominent ? 0.25 : 0), radius: 2, y: 1)
            .frame(minWidth: 200)
            .padding(.vertical, 13)
            .padding(.horizontal, 24)
            .contentShape(Capsule())
            .glassSurface(Capsule(), tint: prominent ? (tint ?? accent).opacity(0.85) : nil, interactive: true)
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// Small button for the toolbars on the screens: plain text that turns into a
/// glass capsule when active (a light pill when it already sits on glass).
struct ChipButtonStyle: ButtonStyle {
    var active = false
    @Environment(\.insideGlassPanel) private var insideGlassPanel

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(active ? .ink : .ink.opacity(configuration.isPressed ? 0.9 : 0.68))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .contentShape(Capsule())
        if active && insideGlassPanel {
            label.background(Capsule().fill(.ink.opacity(0.18)).overlay(Capsule().strokeBorder(.ink.opacity(0.12))))
        } else if active {
            label
                .glassSurface(Capsule(), interactive: true)
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.spring(duration: 0.25), value: configuration.isPressed)
        } else {
            label
        }
    }
}

/// Uppercase label at the top of a card.
struct CardTitle: View {
    let icon: String
    let text: String
    var badge: String?
    var badgeColor: Color = .ink.opacity(0.6)

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
            Text(text.uppercased()).font(.system(size: 11, weight: .bold)).tracking(0.8)
            Spacer()
            if let badge {
                Text(badge)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .foregroundStyle(.ink.opacity(0.7))
        .frame(height: 22)
    }
}

// MARK: - Energy

/// Saving energy: the animated backgrounds and planets, and the Status
/// refresh, run only while their window can be seen (not minimized, covered,
/// on another Space or hidden with the app). Animations also stop under Low
/// Power Mode and "Reduce motion".
private struct WindowVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

private struct AnimationsAllowedKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether the window that shows this view can be seen.
    var windowVisible: Bool {
        get { self[WindowVisibleKey.self] }
        set { self[WindowVisibleKey.self] = newValue }
    }

    /// Whether decorative animations should run.
    var animationsAllowed: Bool {
        get { self[AnimationsAllowedKey.self] }
        set { self[AnimationsAllowedKey.self] = newValue }
    }
}

/// Low Power Mode, kept current.
@MainActor
@Observable
final class PowerState {
    static let shared = PowerState()
    private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private init() {
        NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { PowerState.shared.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }
}

extension View {
    /// Put on the root view of a window: publishes `windowVisible` and
    /// `animationsAllowed` to everything inside it.
    func tracksWindowVisibility() -> some View {
        modifier(WindowVisibilityTracker())
    }
}

private struct WindowVisibilityTracker: ViewModifier {
    @State private var visible = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .environment(\.windowVisible, visible)
            .environment(\.animationsAllowed, visible && !reduceMotion && !PowerState.shared.lowPower)
            .background(WindowOcclusionReader { visible = $0 })
    }
}

/// Reports whether its window is visible, from macOS's occlusion state.
private struct WindowOcclusionReader: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onChange = onChange
    }

    final class ReaderView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?
        private var last: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else {
                report(false)
                return
            }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
            update()
        }

        private func update() {
            report(window?.occlusionState.contains(.visible) ?? false)
        }

        private func report(_ visible: Bool) {
            guard visible != last else { return }
            last = visible
            // Not during a view update: SwiftUI may be laying this view out.
            DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }
}
