import SwiftUI

/// Every color and the logo live here, so the final brand replaces one file.
enum Brand {
    static let accent = Color(red: 0.24, green: 0.52, blue: 0.98)
    static let accentDeep = Color(red: 0.36, green: 0.27, blue: 0.93)
    static let gradient = LinearGradient(
        colors: [accent, accentDeep],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let background = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
}

/// Placeholder until the real logo exists. To use the final artwork, add it as
/// an image named "Logo" and return `Image("Logo").resizable()` here.
struct LogoView: View {
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(Brand.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "sparkles")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .shadow(color: Brand.accent.opacity(0.35), radius: size * 0.15, y: size * 0.06)
    }
}

/// Rounded panel used by every screen.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.quaternary, lineWidth: 1)
            )
    }
}

/// Large colored header shown at the top of each screen.
struct ScreenHeader: View {
    let section: AppSection
    var detail: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: section.symbol)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(section.tint.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(section.title).font(.largeTitle.bold())
                Text(detail ?? section.subtitle)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func string(_ bytes: UInt64) -> String {
        string(Int64(clamping: bytes))
    }
}
