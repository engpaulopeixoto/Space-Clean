import SwiftUI

struct StatusSnapshot: Decodable {
    let host: String?
    let uptime: String?
    let healthScore: Int?
    let healthScoreMsg: String?
    let hardware: Hardware?
    let cpu: CPU?
    let memory: Memory?
    let disks: [Disk]?
    let batteries: [Battery]?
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
        let coreCount: Int?
        enum CodingKeys: String, CodingKey {
            case usage
            case coreCount = "core_count"
        }
    }

    struct Memory: Decodable {
        let used: UInt64
        let total: UInt64
        let usedPercent: Double
        let pressure: String?
        enum CodingKeys: String, CodingKey {
            case used, total, pressure
            case usedPercent = "used_percent"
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
        enum CodingKeys: String, CodingKey {
            case percent, status, health
            case cycleCount = "cycle_count"
        }
    }

    struct Proc: Decodable, Identifiable {
        let pid: Int
        let name: String
        let cpu: Double
        let memory: Double
        var id: Int { pid }
    }

    enum CodingKeys: String, CodingKey {
        case host, uptime, hardware, cpu, memory, disks, batteries
        case healthScore = "health_score"
        case healthScoreMsg = "health_score_msg"
        case topProcesses = "top_processes"
    }
}

struct StatusView: View {
    @Environment(SCEngine.self) private var engine
    @State private var snapshot: StatusSnapshot?
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(section: .status, detail: subtitle)

                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }

                if let snapshot {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                        if let score = snapshot.healthScore {
                            MetricGauge(title: "Saúde", value: Double(score) / 100, label: "\(score)", tint: scoreColor(score))
                        }
                        if let cpu = snapshot.cpu {
                            MetricGauge(title: "CPU", value: cpu.usage / 100, label: String(format: "%.0f%%", cpu.usage), tint: .blue)
                        }
                        if let memory = snapshot.memory {
                            MetricGauge(
                                title: "Memória",
                                value: memory.usedPercent / 100,
                                label: "\(ByteFormat.string(memory.used)) de \(ByteFormat.string(memory.total))",
                                tint: .purple
                            )
                        }
                        ForEach(Array((snapshot.disks ?? []).enumerated()), id: \.offset) { _, disk in
                            MetricGauge(
                                title: disk.mount == "/" ? "Disco" : disk.mount,
                                value: disk.usedPercent / 100,
                                label: "\(ByteFormat.string(disk.total > disk.used ? disk.total - disk.used : 0)) livres",
                                tint: disk.usedPercent > 90 ? .red : .teal
                            )
                        }
                        if let battery = snapshot.batteries?.first, let percent = battery.percent {
                            MetricGauge(title: "Bateria", value: percent / 100, label: String(format: "%.0f%%", percent), tint: .green)
                        }
                    }

                    if let processes = snapshot.topProcesses, !processes.isEmpty {
                        Card {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Processos que mais usam CPU").font(.headline)
                                ForEach(processes.prefix(8)) { proc in
                                    HStack {
                                        Text(proc.name).lineLimit(1)
                                        Spacer()
                                        Text(String(format: "%.1f%% CPU", proc.cpu)).monospacedDigit()
                                        Text(String(format: "%.1f%% mem", proc.memory))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                            .frame(width: 80, alignment: .trailing)
                                    }
                                }
                            }
                        }
                    }
                } else if errorText == nil {
                    ProgressView("Coletando informações do sistema...")
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(28)
        }
        .task {
            // Refresh while the screen is open; the task ends when it closes.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var subtitle: String? {
        guard let snapshot else { return nil }
        let parts = [snapshot.hardware?.model, snapshot.hardware?.osVersion, snapshot.uptime.map { "ligado há \($0)" }]
        let text = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? snapshot.healthScoreMsg : text
    }

    private func load() async {
        do {
            snapshot = try await engine.json(StatusSnapshot.self, ["status", "--json"])
            errorText = nil
        } catch {
            errorText = "Não foi possível ler o status: \(error.localizedDescription)"
        }
    }

    private func scoreColor(_ score: Int) -> Color {
        switch score {
        case 80...: .green
        case 50..<80: .orange
        default: .red
        }
    }
}

private struct MetricGauge: View {
    let title: String
    let value: Double
    let label: String
    let tint: Color

    var body: some View {
        Card {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(tint.opacity(0.15), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: min(max(value, 0), 1))
                        .stroke(tint.gradient, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut, value: value)
                    Text(String(format: "%.0f%%", min(max(value, 0), 1) * 100))
                        .font(.caption.bold())
                        .monospacedDigit()
                }
                .frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(label)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        }
    }
}
