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
    /// The logo's own gradient (#3D85FA to #5B45ED).
    static let logoGradient = Gradient(colors: [
        Color(red: 0x3D / 255, green: 0x85 / 255, blue: 0xFA / 255),
        Color(red: 0x5B / 255, green: 0x45 / 255, blue: 0xED / 255),
    ])
    static let background = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
}

/// The Space Clean mark: a ringed planet with two sparkles on the brand
/// gradient. Drawn in vector so it stays sharp at any size; the reference
/// artwork is app/design/logo/logo.svg (an 824-unit tile inside a 1024 canvas),
/// and every coordinate below is taken from that tile.
struct LogoView: View {
    var size: CGFloat = 32
    var shadow = true

    var body: some View {
        Canvas { context, canvas in
            LogoArtwork.draw(in: &context, side: canvas.width)
        }
        .frame(width: size, height: size)
        .shadow(color: shadow ? Brand.accentDeep.opacity(0.35) : .clear, radius: size * 0.12, y: size * 0.05)
    }
}

enum LogoArtwork {
    private static let tile: CGFloat = 824
    private static let center = CGPoint(x: 412, y: 440)

    /// The parts of the mark, drawn as separate layers in the Liquid Glass
    /// app icon (see `AppIconLayers`).
    enum Part: CaseIterable {
        case planet, sparkles
    }

    static func draw(in context: inout GraphicsContext, side: CGFloat) {
        context.scaleBy(x: side / tile, y: side / tile)

        let background = Path(roundedRect: CGRect(x: 0, y: 0, width: tile, height: tile), cornerRadius: 185, style: .continuous)
        context.fill(background, with: .linearGradient(Brand.logoGradient, startPoint: .zero, endPoint: CGPoint(x: tile, y: tile)))
        drawPlanet(in: &context)
        drawSparkles(in: &context)
    }

    /// One part alone, on a transparent `side` square that stands for the
    /// whole tile (the icon's full canvas).
    static func draw(_ part: Part, in context: inout GraphicsContext, side: CGFloat) {
        context.scaleBy(x: side / tile, y: side / tile)
        switch part {
        case .planet: drawPlanet(in: &context)
        case .sparkles: drawSparkles(in: &context)
        }
    }

    private static func drawPlanet(in context: inout GraphicsContext) {
        let ring = ringPath()
        let ringStyle = StrokeStyle(lineWidth: 30, lineCap: .round)
        context.stroke(ring, with: .color(.white), style: ringStyle)

        let planet = Path(ellipseIn: CGRect(x: center.x - 180, y: center.y - 180, width: 360, height: 360))
        context.fill(planet, with: .radialGradient(
            Gradient(stops: [
                .init(color: .white, location: 0),
                .init(color: Color(red: 0.86, green: 0.91, blue: 1), location: 0.55),
                .init(color: Color(red: 0.66, green: 0.76, blue: 1), location: 1),
            ]),
            center: CGPoint(x: center.x - 54, y: center.y - 72),
            startRadius: 0,
            endRadius: 288
        ))

        // The near half of the ring passes in front of the planet. Splitting it
        // along the ring's own tilted axis puts the seam at the ring's tips,
        // outside the planet, so the stroke never shows a step.
        var front = context
        front.clip(to: Path(CGRect(x: -tile, y: 0, width: tile * 2, height: tile)).applying(ringTransform))
        front.stroke(ring, with: .color(.white), style: ringStyle)
    }

    private static func drawSparkles(in context: inout GraphicsContext) {
        context.fill(sparkle(at: CGPoint(x: 635, y: 220), arm: 70), with: .color(.white))
        context.fill(sparkle(at: CGPoint(x: 200, y: 195), arm: 40), with: .color(.white.opacity(0.85)))
        context.fill(Path(ellipseIn: CGRect(x: 218, y: 678, width: 24, height: 24)), with: .color(.white.opacity(0.7)))
        context.fill(Path(ellipseIn: CGRect(x: 651, y: 651, width: 18, height: 18)), with: .color(.white.opacity(0.6)))
    }

    /// Ring space (origin at the planet's center, x along the ring) to tile space.
    private static let ringTransform = CGAffineTransform(rotationAngle: -18 * .pi / 180)
        .concatenating(CGAffineTransform(translationX: center.x, y: center.y))

    private static func ringPath() -> Path {
        Path(ellipseIn: CGRect(x: -300, y: -92, width: 600, height: 184)).applying(ringTransform)
    }

    /// Four-pointed star whose curved sides bend through points near its center.
    private static func sparkle(at c: CGPoint, arm a: CGFloat) -> Path {
        let k = a * 12 / 70
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - a))
        p.addQuadCurve(to: CGPoint(x: c.x + a, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + a), control: CGPoint(x: c.x + k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x - a, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - a), control: CGPoint(x: c.x - k, y: c.y - k))
        p.closeSubpath()
        return p
    }
}

/// The macOS app icon: the logo tile on Apple's 1024 grid (100-unit margin)
/// with a soft drop shadow, as the Dock and Finder expect.
struct AppIconView: View {
    var body: some View {
        LogoView(size: 824, shadow: false)
            .shadow(color: .black.opacity(0.28), radius: 18, y: 12)
            .frame(width: 1024, height: 1024)
    }

    @MainActor
    static func image() -> NSImage? {
        let renderer = ImageRenderer(content: AppIconView())
        renderer.scale = 1
        return renderer.nsImage
    }

    /// The mark's parts as 1024 px transparent PNGs, the layers of the Liquid
    /// Glass icon (AppIcon.icon) that build_app.sh compiles with actool.
    @MainActor
    static func exportLayers(to folder: URL) -> Bool {
        for part in LogoArtwork.Part.allCases {
            let view = Canvas { context, canvas in
                LogoArtwork.draw(part, in: &context, side: canvas.width)
            }
            .frame(width: 1024, height: 1024)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            guard let cg = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]),
                  (try? data.write(to: folder.appendingPathComponent("\(part).png"))) != nil
            else { return false }
        }
        return true
    }

    /// Writes a 1024 px PNG, used by build_app.sh to make AppIcon.icns.
    @MainActor
    static func exportPNG(to url: URL) -> Bool {
        let renderer = ImageRenderer(content: AppIconView())
        renderer.scale = 1
        guard let cg = renderer.cgImage else { return false }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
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
