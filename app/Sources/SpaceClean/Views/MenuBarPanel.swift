import AppKit
import SwiftUI

/// Totals of what Space Clean has done, read from `sc history --json`.
struct HistoryTotals {
    var cleanedBytes: Int64 = 0
    var uninstalled = 0
    var optimized = 0

    struct Response: Decodable { let sessions: [Session] }
    struct Session: Decodable {
        let command: String
        let items: Int?
        let size: String?
    }

    init() {}

    init(_ response: Response) {
        for session in response.sessions {
            switch session.command {
            case "clean":
                cleanedBytes += session.size.flatMap { ByteParse.lastSize(in: $0) } ?? 0
            case "uninstall":
                uninstalled += session.items ?? 0
            case "optimize":
                optimized += 1
            default:
                break
            }
        }
    }
}

/// Calls `onChange` with the window's visibility, at once and on every change.
private struct VisibilityChangeReader: View {
    let onChange: (Bool) -> Void
    @Environment(\.windowVisible) private var visible

    var body: some View {
        Color.clear.onChange(of: visible, initial: true) { _, now in onChange(now) }
    }
}

/// The live snapshot behind the menu bar panel. It only polls while the panel
/// is open, so the menu bar icon costs nothing the rest of the time.
@MainActor
@Observable
final class MenuBarModel {
    var snapshot: StatusSnapshot?
    var totals = HistoryTotals()
    var rxHistory: [Double] = []
    var memoryHistory: [Double] = []
    private var task: Task<Void, Never>?

    func start(engine: SCEngine) {
        guard task == nil else { return }
        task = Task {
            if let history = try? await engine.json(HistoryTotals.Response.self, ["history", "--json", "--limit", "200"]) {
                totals = HistoryTotals(history)
            }
            while !Task.isCancelled {
                if let value = try? await engine.json(StatusSnapshot.self, ["status", "--json"]) {
                    snapshot = value
                    let main = value.network?.first { $0.ip?.isEmpty == false } ?? value.network?.first
                    push(&rxHistory, main?.rx ?? 0)
                    if let memory = value.memory { push(&memoryHistory, memory.usedPercent) }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func push(_ list: inout [Double], _ value: Double) {
        list.append(value)
        if list.count > 30 { list.removeFirst(list.count - 30) }
    }
}

struct MenuBarPanel: View {
    @Environment(SCEngine.self) private var engine
    @Environment(\.openWindow) private var openWindow
    @Environment(SystemToggles.self) private var toggles
    @State private var model = MenuBarModel()
    @State private var watcher = AppWatcher.shared

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = model.snapshot {
                header(s)
                LazyVGrid(columns: columns, spacing: 8) {
                    cpuTile(s)
                    memoryTile(s)
                    diskTile(s)
                    networkTile(s)
                }
                batteryTile(s)
                processes(s)
            } else {
                VStack(spacing: 10) {
                    PlanetView(style: .sun, size: 90)
                    Text("Lendo os sensores...")
                        .font(.system(size: 12))
                        .foregroundStyle(.ink.opacity(0.6))
                }
                .frame(maxWidth: .infinity, minHeight: 300)
            }
            alerts
            footer
        }
        .padding(12)
        .frame(width: 360)
        .background { PanelBackdrop() }
        .foregroundStyle(.ink)
        .environment(\.insideGlassPanel, true)
        // Poll only while the panel is on screen. A menu bar panel keeps its
        // view alive when it closes and SwiftUI does not reliably call
        // onDisappear, so the window's own visibility drives the polling.
        .background(VisibilityChangeReader { visible in
            if visible {
                model.start(engine: engine)
                toggles.refresh()
            } else {
                model.stop()
            }
        })
        .tracksWindowVisibility()
        .onDisappear { model.stop() }
    }

    // MARK: Header

    private func header(_ s: StatusSnapshot) -> some View {
        let score = s.healthScore ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                PlanetView(style: .sun, size: 34)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(score)")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                    Text(Self.healthLabel(score))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Self.healthColor(score))
                }
                Spacer()
                LogoView(size: 26, shadow: false)
            }
            HStack(spacing: 5) {
                if let cpu = s.hardware?.cpuModel { chip(cpu.replacingOccurrences(of: "Apple ", with: "")) }
                if let ram = s.hardware?.totalRam { chip(ram.replacingOccurrences(of: ".0 GB", with: " GB")) }
                if let os = s.hardware?.osVersion { chip(os) }
                if let uptime = s.uptime { chip("ligado há " + Self.uptime(uptime)) }
            }
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.ink.opacity(0.08), in: Capsule())
            .foregroundStyle(.ink.opacity(0.75))
    }

    // MARK: Tiles

    private func cpuTile(_ s: StatusSnapshot) -> some View {
        let cpu = s.cpu
        return Tile(icon: "cpu", title: "CPU", badge: s.thermal?.cpuTemp.flatMap { $0 > 0 ? "\(Int($0))°C" : nil }) {
            Value(Int((cpu?.usage ?? 0).rounded()), unit: "%")
            if let cores = cpu?.perCore, !cores.isEmpty {
                CoreBars(values: cores).frame(height: 18).clipped()
            } else {
                ProgressBar(fraction: (cpu?.usage ?? 0) / 100, color: Theme.accent)
            }
            Caption(cpu?.coreCount.map { "\($0) núcleos" } ?? "")
        }
    }

    private func memoryTile(_ s: StatusSnapshot) -> some View {
        let memory = s.memory
        let (label, color) = Self.pressure(memory?.pressure)
        return Tile(icon: "memorychip", title: "Memória", badge: label, badgeColor: color) {
            Value(Int((memory?.usedPercent ?? 0).rounded()), unit: "%")
            Sparkline(values: model.memoryHistory, maxValue: 100, color: Theme.accent)
                .frame(height: 18)
            Caption(memory.map { "\(Self.ram($0.used)) de \(Self.ram($0.total))" } ?? "")
        }
    }

    private func diskTile(_ s: StatusSnapshot) -> some View {
        let disk = s.disks?.first { $0.mount == "/" } ?? s.disks?.first
        let free = disk.map { $0.total > $0.used ? $0.total - $0.used : 0 } ?? 0
        let parts = ByteFormat.string(free).split(separator: " ")
        return Tile(icon: "internaldrive", title: "Livre") {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(parts.first.map(String.init) ?? "–")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text(parts.dropFirst().joined())
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.ink.opacity(0.6))
            }
            ProgressBar(fraction: (disk?.usedPercent ?? 0) / 100, color: Theme.accent)
                .frame(height: 18)
            Caption(disk.map { "\(Int($0.usedPercent.rounded()))% de \(Int((Double($0.total) / 1e9).rounded())) GB usado" } ?? "")
        }
    }

    private func networkTile(_ s: StatusSnapshot) -> some View {
        let main = s.network?.first { $0.ip?.isEmpty == false } ?? s.network?.first
        let rx = Self.rate(main?.rx ?? 0)
        let tx = Self.rate(main?.tx ?? 0)
        return Tile(icon: "network", title: "Rede", badge: main?.name == "en0" ? "Wi-Fi" : main?.name) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(rx.0).font(.system(size: 22, weight: .bold, design: .rounded))
                Text(rx.1).font(.system(size: 11, weight: .semibold)).foregroundStyle(.ink.opacity(0.6))
            }
            Sparkline(values: model.rxHistory, maxValue: nil, color: Theme.accent)
                .frame(height: 18)
            Caption("envio \(tx.0) \(tx.1)")
        }
    }

    private func batteryTile(_ s: StatusSnapshot) -> some View {
        let battery = s.batteries?.first
        let power = s.thermal?.systemPower
        return GlassCard(padding: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    CardTitle(icon: battery == nil ? "bolt.fill" : "battery.100", text: battery == nil ? "Energia" : "Bateria",
                              badge: battery?.cycleCount.map { "\($0) ciclos" })
                    if let battery {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(Int(battery.percent ?? 0))%")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                            Text(Self.batteryStatus(battery.status))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.ink.opacity(0.6))
                        }
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if let capacity = battery?.capacity { Caption("saúde \(Int(capacity))%") }
                    if let temp = s.thermal?.batteryTemp, temp > 0 { Caption("\(Int(temp.rounded()))°C") }
                    if let power, power > 0 { Caption(String(format: "%.1f W em uso", power).replacingOccurrences(of: ".", with: ",")) }
                }
            }
        }
    }

    private func processes(_ s: StatusSnapshot) -> some View {
        let list = (s.topProcesses ?? []).sorted { $0.cpu > $1.cpu }.prefix(5)
        return GlassCard(padding: 10) {
            VStack(spacing: 6) {
                HStack {
                    Text("Principais processos").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Memória").frame(width: 70, alignment: .trailing)
                    Text("% CPU").frame(width: 46, alignment: .trailing)
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.ink.opacity(0.5))
                ForEach(Array(list)) { process in
                    HStack(spacing: 6) {
                        if let icon = NSRunningApplication(processIdentifier: pid_t(process.pid))?.icon {
                            Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "gearshape").font(.system(size: 10)).foregroundStyle(.ink.opacity(0.45))
                                .frame(width: 14, height: 14)
                        }
                        Text(process.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text(process.memoryBytes.map { ByteFormat.string($0) } ?? "–")
                            .foregroundStyle(.ink.opacity(0.7))
                            .frame(width: 70, alignment: .trailing)
                        Text(String(format: "%.1f", process.cpu).replacingOccurrences(of: ".", with: ","))
                            .foregroundStyle(process.cpu > 50 ? Theme.warn : .ink.opacity(0.85))
                            .frame(width: 46, alignment: .trailing)
                    }
                    .font(.system(size: 11.5, design: .rounded))
                }
            }
        }
    }

    // MARK: Alerts

    /// Low disk and apps that left leftovers behind: one tap to the right screen.
    @ViewBuilder
    private var alerts: some View {
        if let disk = DiskWatch.status(), disk.low {
            Button { show(.clean) } label: {
                Label("Pouco espaço: \(ByteFormat.string(disk.free)) livres. Limpar agora",
                      systemImage: "externaldrive.badge.exclamationmark")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(PanelButtonStyle(active: true))
        }
        if !watcher.pending.isEmpty {
            Button { show(nil, request: "leftovers") } label: {
                Label(watcher.pending.count == 1
                      ? "\(watcher.pending[0].name) deixou arquivos para trás"
                      : "\(watcher.pending.count) apps removidos deixaram arquivos",
                      systemImage: "trash")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(PanelButtonStyle(active: true))
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                total(model.totals.cleanedBytes > 0 ? ByteFormat.string(model.totals.cleanedBytes) : "0", "limpos")
                total("\(model.totals.uninstalled)", "desinstalados")
                total("\(model.totals.optimized)", "otimizações")
            }
            .padding(.vertical, 8)
            .background(.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: GlassRadius.panelTile, style: .continuous))
            HStack(spacing: 8) {
                Button { toggles.setKeepAwake(!toggles.keepAwake) } label: {
                    Label("Tela ligada", systemImage: toggles.keepAwake ? "sun.max.fill" : "sun.max")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PanelButtonStyle(active: toggles.keepAwake))
                .help("Impede a tela e o Mac de dormir até você desligar")
                Button { toggles.setOpenAtLogin(!toggles.openAtLogin) } label: {
                    Label("Abrir ao iniciar", systemImage: toggles.openAtLogin ? "checkmark.circle.fill" : "power.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PanelButtonStyle(active: toggles.openAtLogin))
                .help("Abre o Space Clean na barra de menus quando você entra no Mac")
            }
            if let error = toggles.loginError {
                Caption(error)
            }
            HStack(spacing: 8) {
                Button { show(nil) } label: {
                    Label("Abrir o Space Clean", systemImage: "macwindow")
                }
                .buttonStyle(PanelButtonStyle(prominent: true))
                Button { show(.clean) } label: {
                    Label("Limpar", systemImage: "sparkles")
                }
                .buttonStyle(PanelButtonStyle())
                Button { show(nil, request: "leftovers") } label: {
                    Image(systemName: "archivebox")
                }
                .buttonStyle(PanelButtonStyle())
                .help("Resíduos de apps removidos")
                Button { show(.history) } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .buttonStyle(PanelButtonStyle())
                .help("Histórico")
                Spacer()
                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(PanelButtonStyle())
                .help("Encerrar o Space Clean")
            }
        }
    }

    private func total(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 16, weight: .bold, design: .rounded))
            Text(label).font(.system(size: 10)).foregroundStyle(.ink.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
    }

    private func show(_ section: AppSection?, request: String? = nil) {
        if let wanted = request ?? section?.rawValue { UserDefaults.standard.set(wanted, forKey: "requestedSection") }
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Text

    static func healthLabel(_ score: Int) -> String {
        switch score {
        case 85...: "Excelente"
        case 70..<85: "Bom"
        case 50..<70: "Regular"
        default: "Atenção"
        }
    }

    static func healthColor(_ score: Int) -> Color {
        switch score {
        case 70...: Theme.good
        case 50..<70: Theme.warn
        default: Theme.bad
        }
    }

    /// "12h 34m" -> "12 h 34 min"
    static func uptime(_ text: String) -> String {
        text.split(separator: " ").map { part -> String in
            if part.hasSuffix("d") { return part.dropLast() + " d" }
            if part.hasSuffix("h") { return part.dropLast() + " h" }
            if part.hasSuffix("m") { return part.dropLast() + " min" }
            return String(part)
        }.joined(separator: " ")
    }

    /// Memory in binary units, as macOS shows it ("16 GB", not "17,18 GB").
    static func ram(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }

    static func pressure(_ value: String?) -> (String?, Color) {
        switch value {
        case "warn": ("Alta", Theme.warn)
        case "critical": ("Crítica", Theme.bad)
        case nil: (nil, .ink)
        default: ("Normal", Theme.good)
        }
    }

    static func batteryStatus(_ status: String?) -> String {
        switch status {
        case "charged": "carregada"
        case "charging": "carregando"
        case "discharging": "na bateria"
        default: status ?? ""
        }
    }

    static func rate(_ mbs: Double) -> (String, String) {
        if mbs >= 1 { return (String(format: "%.1f", mbs).replacingOccurrences(of: ".", with: ","), "MB/s") }
        return ("\(Int((mbs * 1000).rounded()))", "KB/s")
    }
}

private struct PanelButtonStyle: ButtonStyle {
    var prominent = false
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(active ? Theme.warn : prominent ? Color.white : Color.ink.opacity(0.88))
            .contentShape(Capsule())
            .glassSurface(
                Capsule(),
                tint: prominent ? Theme.accent.opacity(0.85) : active ? Theme.warn.opacity(0.25) : nil,
                interactive: true
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// On macOS 26 and later the menu bar window is Liquid Glass itself: a
/// translucent graphite tint keeps the panel's look and its text legible
/// while letting that glass show through. Earlier, the tint is opaque.
private struct PanelBackdrop: View {
    var body: some View {
        if #available(macOS 26.0, *) {
            LinearGradient(colors: [Color(dark: 0x15171D, light: 0xF6F7FA, opacity: 0.86), Color(dark: 0x0A0B0F, light: 0xE6E9EF, opacity: 0.92)], startPoint: .top, endPoint: .bottom)
        } else {
            LinearGradient(colors: Theme.backdrop, startPoint: .top, endPoint: .bottom)
        }
    }
}

private struct Tile<Content: View>: View {
    let icon: String
    let title: String
    var badge: String?
    var badgeColor: Color = .ink.opacity(0.6)
    @ViewBuilder var content: Content

    var body: some View {
        GlassCard(padding: 10) {
            VStack(alignment: .leading, spacing: 4) {
                CardTitle(icon: icon, text: title, badge: badge, badgeColor: badgeColor)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct Value: View {
    let number: Int
    let unit: String
    init(_ number: Int, unit: String) { self.number = number; self.unit = unit }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text("\(number)")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
            Text(unit).font(.system(size: 11, weight: .semibold)).foregroundStyle(.ink.opacity(0.6))
        }
        .animation(.default, value: number)
    }
}

private struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(.ink.opacity(0.55))
            .lineLimit(1)
    }
}

/// Menu bar glyph ("Disco livre"): a disk gauge, most of its ring filled,
/// with a four-point sparkle inside. Drawn as a template image, so macOS tints
/// it to match the menu bar in light and dark mode.
enum MenuBarIcon {
    @MainActor static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            // Faint full track, then the bold arc over most of it.
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: 7, startAngle: 0, endAngle: 360)
            track.lineWidth = 1.2
            NSColor.black.withAlphaComponent(0.35).setStroke()
            track.stroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: 7, startAngle: 90, endAngle: -150, clockwise: true)
            arc.lineWidth = 2.2
            arc.lineCapStyle = .round
            NSColor.black.setStroke()
            arc.stroke()
            NSColor.black.setFill()
            sparkle(center: center, radius: 4.2).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Space Clean"
        return image
    }()

    /// Four-point star with curved sides.
    private static func sparkle(center c: NSPoint, radius r: CGFloat) -> NSBezierPath {
        let k = r * 0.28
        let path = NSBezierPath()
        path.move(to: NSPoint(x: c.x, y: c.y + r))
        path.curve(to: NSPoint(x: c.x + r, y: c.y), controlPoint1: NSPoint(x: c.x + k, y: c.y + k), controlPoint2: NSPoint(x: c.x + k, y: c.y + k))
        path.curve(to: NSPoint(x: c.x, y: c.y - r), controlPoint1: NSPoint(x: c.x + k, y: c.y - k), controlPoint2: NSPoint(x: c.x + k, y: c.y - k))
        path.curve(to: NSPoint(x: c.x - r, y: c.y), controlPoint1: NSPoint(x: c.x - k, y: c.y - k), controlPoint2: NSPoint(x: c.x - k, y: c.y - k))
        path.curve(to: NSPoint(x: c.x, y: c.y + r), controlPoint1: NSPoint(x: c.x - k, y: c.y + k), controlPoint2: NSPoint(x: c.x - k, y: c.y + k))
        path.close()
        return path
    }
}
