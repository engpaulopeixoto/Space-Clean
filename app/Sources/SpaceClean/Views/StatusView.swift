import AppKit
import SwiftUI

/// The parts of `sc status --json` the app shows. Every field is optional so a
/// metric the Mac does not report (no battery, no GPU usage) just hides.
struct StatusSnapshot: Decodable {
    let uptime: String?
    let procs: Int?
    let healthScore: Int?
    let hardware: Hardware?
    let cpu: CPU?
    let memory: Memory?
    let disks: [Disk]?
    let batteries: [Battery]?
    let network: [Interface]?
    let bluetooth: [Device]?
    let thermal: Thermal?
    let topProcesses: [Proc]?

    struct Hardware: Decodable {
        let model: String?
        let cpuModel: String?
        let totalRam: String?
        let osVersion: String?
        enum CodingKeys: String, CodingKey {
            case model
            case cpuModel = "cpu_model"
            case totalRam = "total_ram"
            case osVersion = "os_version"
        }
    }

    struct CPU: Decodable {
        let usage: Double
        let perCore: [Double]?
        let load1: Double?
        let coreCount: Int?
        enum CodingKeys: String, CodingKey {
            case usage, load1
            case perCore = "per_core"
            case coreCount = "core_count"
        }
    }

    struct Memory: Decodable {
        let used: UInt64
        let total: UInt64
        let usedPercent: Double
        let swapUsed: UInt64?
        let pressure: String?
        enum CodingKeys: String, CodingKey {
            case used, total, pressure
            case usedPercent = "used_percent"
            case swapUsed = "swap_used"
        }
    }

    struct Disk: Decodable {
        let mount: String
        let used: UInt64
        let total: UInt64
        let usedPercent: Double
        let external: Bool?
        enum CodingKeys: String, CodingKey {
            case mount, used, total, external
            case usedPercent = "used_percent"
        }
    }

    struct Battery: Decodable {
        let percent: Double?
        let status: String?
        let health: String?
        let cycleCount: Int?
        let capacity: Double?
        enum CodingKeys: String, CodingKey {
            case percent, status, health, capacity
            case cycleCount = "cycle_count"
        }
    }

    struct Interface: Decodable {
        let name: String
        let rx: Double
        let tx: Double
        let ip: String?
        enum CodingKeys: String, CodingKey {
            case name, ip
            case rx = "rx_rate_mbs"
            case tx = "tx_rate_mbs"
        }
    }

    struct Device: Decodable {
        let name: String
        let connected: Bool?
        let battery: String?
    }

    struct Thermal: Decodable {
        let cpuTemp: Double?
        let batteryTemp: Double?
        let systemPower: Double?
        let adapterPower: Double?
        enum CodingKeys: String, CodingKey {
            case cpuTemp = "cpu_temp"
            case batteryTemp = "battery_temp"
            case systemPower = "system_power"
            case adapterPower = "adapter_power"
        }
    }

    struct Proc: Decodable, Identifiable {
        let pid: Int
        let name: String
        let cpu: Double
        let memory: Double
        let memoryBytes: UInt64?
        var id: Int { pid }
        enum CodingKeys: String, CodingKey {
            case pid, name, cpu, memory
            case memoryBytes = "memory_bytes"
        }
    }

    enum CodingKeys: String, CodingKey {
        case uptime, procs, hardware, cpu, memory, disks, batteries, network, bluetooth, thermal
        case healthScore = "health_score"
        case topProcesses = "top_processes"
    }
}

struct StatusView: View {
    @Environment(\.windowVisible) private var windowVisible
    @Environment(SCEngine.self) private var engine
    @State private var snapshot: StatusSnapshot?
    @State private var errorText: String?
    @State private var memoryHistory: [Double] = []
    @State private var rxHistory: [Double] = []
    @State private var txHistory: [Double] = []

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        Group {
            if let snapshot {
                ScrollView {
                    VStack(spacing: 12) {
                        LazyVGrid(columns: columns, spacing: 12) {
                            healthCard(snapshot)
                            cpuCard(snapshot)
                            memoryCard(snapshot)
                            diskCard(snapshot)
                            batteryCard(snapshot)
                            networkCard(snapshot)
                            bluetoothCard(snapshot)
                            systemCard(snapshot)
                        }
                        ProcessTable(processes: snapshot.topProcesses ?? [])
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 18)
                    .padding(.top, 4)
                }
                .scrollIndicators(.never)
            } else if let errorText {
                FailureView(message: errorText) { Task { await refresh() } }
            } else {
                VStack(spacing: 14) {
                    PlanetView(style: .sun, size: 160)
                    Text("Lendo os sensores...").foregroundStyle(.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Each refresh runs `spaceclean status`: only while the window is seen.
        .task(id: windowVisible) {
            while windowVisible, !Task.isCancelled {
                await refresh()
                // A refresh costs almost a second of CPU, so not too often.
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func refresh() async {
        do {
            let value = try await engine.json(StatusSnapshot.self, ["status", "--json"])
            snapshot = value
            errorText = nil
            if let memory = value.memory { append(&memoryHistory, memory.usedPercent) }
            let main = value.network?.first { $0.ip?.isEmpty == false } ?? value.network?.first
            append(&rxHistory, main?.rx ?? 0)
            append(&txHistory, main?.tx ?? 0)
        } catch {
            if snapshot == nil { errorText = error.localizedDescription }
        }
    }

    private func append(_ history: inout [Double], _ value: Double) {
        history.append(value)
        if history.count > 40 { history.removeFirst(history.count - 40) }
    }

    // MARK: Cards

    private func healthCard(_ s: StatusSnapshot) -> some View {
        let score = s.healthScore ?? 0
        let label = score >= 85 ? "Ótima" : score >= 70 ? "Boa" : score >= 50 ? "Atenção" : "Crítica"
        return MetricCard(icon: "sun.max", title: "Saúde", badge: shortChip(s)) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    BigNumber(value: "\(score)", unit: label)
                    Spacer(minLength: 0)
                    Text(s.uptime.map { "ligado há \($0)" } ?? "")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                PlanetView(style: .sun, size: 86)
            }
        }
    }

    private func cpuCard(_ s: StatusSnapshot) -> some View {
        let cpu = s.cpu
        let temp = s.thermal?.cpuTemp ?? 0
        return MetricCard(icon: "cpu", title: "CPU", badge: temp > 0 ? "\(Int(temp))°C" : nil) {
            VStack(alignment: .leading, spacing: 8) {
                BigNumber(value: "\(Int((cpu?.usage ?? 0).rounded()))", unit: "%")
                CoreBars(values: cpu?.perCore ?? [])
                Text(cpuFooter(cpu))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    private func memoryCard(_ s: StatusSnapshot) -> some View {
        let memory = s.memory
        let (badge, color) = pressureBadge(memory?.pressure)
        return MetricCard(icon: "memorychip", title: "Memória", badge: badge, badgeColor: color) {
            VStack(alignment: .leading, spacing: 8) {
                BigNumber(value: "\(Int((memory?.usedPercent ?? 0).rounded()))", unit: "%")
                Sparkline(values: memoryHistory, maxValue: 100, color: Theme.accent)
                    .frame(height: 26)
                Text(memory.map { m in
                    var text = "\(ByteFormat.string(m.used)) de \(ByteFormat.string(m.total))"
                    if let swap = m.swapUsed, swap > 0 { text += " · \(ByteFormat.string(swap)) de swap" }
                    return text
                } ?? "")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    private func diskCard(_ s: StatusSnapshot) -> some View {
        let disk = s.disks?.first { $0.mount == "/" } ?? s.disks?.first
        let free = disk.map { $0.total > $0.used ? $0.total - $0.used : 0 } ?? 0
        return MetricCard(icon: "internaldrive", title: "Espaço livre", badge: disk.map { ByteFormat.string($0.total) }) {
            VStack(alignment: .leading, spacing: 8) {
                BigNumber(value: ByteFormat.string(free), unit: "")
                ProgressBar(fraction: (disk?.usedPercent ?? 0) / 100, color: (disk?.usedPercent ?? 0) > 90 ? Color(hex: 0xF5C26B) : Theme.accent)
                Text(disk.map { "\(ByteFormat.string($0.used)) usados · \(Int($0.usedPercent.rounded()))%" } ?? "")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    @ViewBuilder
    private func batteryCard(_ s: StatusSnapshot) -> some View {
        if let battery = s.batteries?.first {
            let health = battery.capacity.map { "\(Int($0))% de saúde" } ?? battery.health
            MetricCard(icon: "battery.100", title: "Bateria", badge: health) {
                VStack(alignment: .leading, spacing: 8) {
                    BigNumber(value: "\(Int(battery.percent ?? 0))", unit: "%")
                    ProgressBar(fraction: (battery.percent ?? 0) / 100, color: (battery.percent ?? 100) < 20 ? Color(hex: 0xFF7A7A) : Theme.accent)
                    Text([batteryStatus(battery.status), battery.cycleCount.map { "\($0) ciclos" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
        } else {
            MetricCard(icon: "powerplug", title: "Energia", badge: nil) {
                VStack(alignment: .leading, spacing: 8) {
                    BigNumber(value: s.thermal?.systemPower.map { String(format: "%.0f", $0) } ?? "–", unit: "W")
                    Text("consumo do sistema").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                }
            }
        }
    }

    private func networkCard(_ s: StatusSnapshot) -> some View {
        let main = s.network?.first { $0.ip?.isEmpty == false } ?? s.network?.first
        let (value, unit) = rate(main?.rx ?? 0)
        return MetricCard(icon: "network", title: "Rede", badge: main?.name) {
            VStack(alignment: .leading, spacing: 8) {
                BigNumber(value: value, unit: unit)
                ZStack {
                    Sparkline(values: rxHistory, maxValue: nil, color: Theme.accent)
                    Sparkline(values: txHistory, maxValue: rxHistory.max(), color: .white.opacity(0.45))
                }
                .frame(height: 26)
                let (up, upUnit) = rate(main?.tx ?? 0)
                Text("download · envio \(up) \(upUnit)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    private func bluetoothCard(_ s: StatusSnapshot) -> some View {
        let devices = (s.bluetooth ?? []).filter { $0.connected ?? false }
        return MetricCard(icon: "dot.radiowaves.left.and.right", title: "Bluetooth", badge: devices.isEmpty ? nil : "\(devices.count)") {
            VStack(alignment: .leading, spacing: 6) {
                if devices.isEmpty {
                    Text("Nenhum aparelho conectado")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.55))
                }
                ForEach(devices.prefix(4), id: \.name) { device in
                    HStack {
                        Circle().fill(Color(hex: 0x5FD38D)).frame(width: 6, height: 6)
                        Text(device.name).font(.system(size: 12.5)).lineLimit(1)
                        Spacer()
                        if let level = device.battery, !level.isEmpty {
                            Text(level).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func systemCard(_ s: StatusSnapshot) -> some View {
        MetricCard(icon: "laptopcomputer", title: "Sistema", badge: nil) {
            VStack(alignment: .leading, spacing: 5) {
                Text(s.hardware?.model ?? "Mac").font(.system(size: 17, weight: .bold))
                ForEach([s.hardware?.cpuModel, s.hardware?.totalRam.map { "\($0) de memória" }, s.hardware?.osVersion, s.procs.map { "\($0) processos" }].compactMap { $0 }, id: \.self) { line in
                    Text(line).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Helpers

    private func shortChip(_ s: StatusSnapshot) -> String? {
        s.hardware?.cpuModel?.replacingOccurrences(of: "Apple ", with: "")
    }

    private func cpuFooter(_ cpu: StatusSnapshot.CPU?) -> String {
        guard let cpu else { return "" }
        var parts: [String] = []
        if let cores = cpu.coreCount { parts.append("\(cores) núcleos") }
        if let load = cpu.load1 { parts.append(String(format: "carga %.1f", load).replacingOccurrences(of: ".", with: ",")) }
        return parts.joined(separator: " · ")
    }

    private func pressureBadge(_ pressure: String?) -> (String?, Color) {
        switch pressure {
        case "warn": ("Pressão alta", Color(hex: 0xF5C26B))
        case "critical": ("Crítica", Color(hex: 0xFF7A7A))
        case nil: (nil, .white)
        default: ("Normal", Color(hex: 0x5FD38D))
        }
    }

    private func batteryStatus(_ status: String?) -> String? {
        switch status {
        case "charged": "carregada"
        case "charging": "carregando"
        case "discharging": "na bateria"
        case let other?: other
        case nil: nil
        }
    }

    private func rate(_ megabytesPerSecond: Double) -> (String, String) {
        if megabytesPerSecond >= 1 {
            return (String(format: "%.1f", megabytesPerSecond).replacingOccurrences(of: ".", with: ","), "MB/s")
        }
        return ("\(Int((megabytesPerSecond * 1000).rounded()))", "KB/s")
    }
}

// MARK: - Pieces

private struct MetricCard<Content: View>: View {
    let icon: String
    let title: String
    let badge: String?
    var badgeColor: Color = .white.opacity(0.6)
    @ViewBuilder var content: Content

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(icon: icon, text: title, badge: badge, badgeColor: badgeColor)
                content
            }
            .frame(height: 140, alignment: .top)
        }
    }
}

private struct BigNumber: View {
    let value: String
    let unit: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
            Text(unit)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
        }
        .animation(.default, value: value)
    }
}

struct CoreBars: View {
    let values: [Double]

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                RoundedRectangle(cornerRadius: 2)
                    .fill(value > 70 ? Color(hex: 0xF5C26B) : Color(hex: 0x5B9BFF))
                    .frame(height: max(3, 26 * value / 100))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 26, alignment: .bottom)
        .animation(.easeInOut(duration: 0.4), value: values)
    }
}

struct ProgressBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.1))
                Capsule()
                    .fill(color.gradient)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 7)
        .padding(.vertical, 9)
        .animation(.easeInOut(duration: 0.4), value: fraction)
    }
}

struct Sparkline: View {
    let values: [Double]
    let maxValue: Double?
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let top = max(maxValue ?? (values.max() ?? 1), 0.0001)
            let step = proxy.size.width / CGFloat(max(values.count - 1, 1))
            let points = values.enumerated().map { index, value in
                CGPoint(x: CGFloat(index) * step, y: proxy.size.height * (1 - CGFloat(min(value / top, 1))))
            }
            ZStack {
                if points.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: proxy.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(color, lineWidth: 1.5)
                }
            }
        }
    }
}

private struct ProcessTable: View {
    let processes: [StatusSnapshot.Proc]

    var body: some View {
        GlassCard(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("PROCESSO (\(processes.count))").frame(maxWidth: .infinity, alignment: .leading)
                    Text("MEMÓRIA").frame(width: 90, alignment: .trailing)
                    Text("% CPU").frame(width: 170, alignment: .trailing)
                    Text("PID").frame(width: 70, alignment: .trailing)
                }
                .font(.system(size: 10.5, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.5))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                ForEach(processes.sorted { $0.cpu > $1.cpu }) { process in
                    HStack {
                        HStack(spacing: 8) {
                            if let icon = NSRunningApplication(processIdentifier: pid_t(process.pid))?.icon {
                                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                            } else {
                                Image(systemName: "gearshape")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.5))
                                    .frame(width: 18, height: 18)
                            }
                            Text(process.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(process.memoryBytes.map { ByteFormat.string($0) } ?? String(format: "%.1f%%", process.memory))
                            .frame(width: 90, alignment: .trailing)
                        HStack(spacing: 8) {
                            ProgressBar(fraction: min(process.cpu, 100) / 100, color: process.cpu > 70 ? Color(hex: 0xFF7A7A) : .white.opacity(0.7))
                                .frame(width: 70)
                            Text(String(format: "%.1f", process.cpu).replacingOccurrences(of: ".", with: ","))
                                .foregroundStyle(process.cpu > 70 ? Color(hex: 0xFF7A7A) : .white)
                                .frame(width: 44, alignment: .trailing)
                        }
                        .frame(width: 170, alignment: .trailing)
                        Text("\(process.pid)")
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 70, alignment: .trailing)
                    }
                    .font(.system(size: 12.5, design: .rounded))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                    .frame(height: 30)
                }
            }
            .padding(.bottom, 6)
        }
    }
}
