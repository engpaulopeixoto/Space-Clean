import SwiftUI

// MARK: - Liquid Glass
//
// The app's surfaces follow Apple's Liquid Glass design (macOS 26 and
// later): controls and panels are glass floating over the night sky, which
// they refract. On macOS 14 and 15, where there is no Liquid Glass, the same
// shapes fall back to a translucent material with a thin light edge, so the
// layout stays the same everywhere.

/// Corner radii, concentric with the window's (macOS 26 windows round their
/// corners more): an inner shape's radius is its container's minus the padding.
enum GlassRadius {
    static let card: CGFloat = 22
    static let row: CGFloat = 14
    static let panelTile: CGFloat = 16
}

extension View {
    /// Puts the view on a piece of glass of the given shape.
    /// - tint: colors the glass, for prominent controls.
    /// - interactive: the glass reacts to the pointer and to presses.
    @ViewBuilder
    func glassSurface(
        _ shape: some Shape = Capsule(),
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint { shape.fill(tint.opacity(0.55)) }
                }
            }
            .overlay(shape.stroke(.white.opacity(0.14), lineWidth: 1))
        }
    }

    /// Lets glass pieces with the same id in `namespace` morph into one
    /// another when they appear and disappear (macOS 26 and later).
    @ViewBuilder
    func glassID(_ id: some Hashable & Sendable, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}

/// Groups nearby glass so it is drawn as one material and its pieces blend
/// and morph into each other (macOS 26 and later).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Inside a glass panel (the menu bar window), glass on glass would look
/// muddy, so cards there are a light fill instead.
private struct InsideGlassPanelKey: EnvironmentKey {
    static let defaultValue = false
}

/// The current screen's accent, for tinted glass.
private struct SectionAccentKey: EnvironmentKey {
    static let defaultValue = Color(hex: 0x5B9BFF)
}

extension EnvironmentValues {
    var insideGlassPanel: Bool {
        get { self[InsideGlassPanelKey.self] }
        set { self[InsideGlassPanelKey.self] = newValue }
    }

    var sectionAccent: Color {
        get { self[SectionAccentKey.self] }
        set { self[SectionAccentKey.self] = newValue }
    }
}

/// A glass circle around an icon, for small round actions (back, close).
struct GlassIconButtonStyle: ButtonStyle {
    var size: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: size, height: size)
            .contentShape(Circle())
            .glassSurface(Circle(), interactive: true)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// A row of options on one glass capsule, the selected one lifted out with a
/// lighter pill that slides between them, like the system's glass toolbars.
struct GlassSegmented<Item: Hashable, Label: View>: View {
    let items: [Item]
    @Binding var selection: Item
    var fontSize: CGFloat = 12.5
    @ViewBuilder var label: (Item) -> Label
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let selected = item == selection
                Button {
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) { selection = item }
                } label: {
                    label(item)
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(selected ? .white : .white.opacity(0.68))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(.white.opacity(0.18))
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassSurface(Capsule())
    }
}
