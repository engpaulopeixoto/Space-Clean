import SwiftUI

struct DiskReport: Decodable {
    let path: String
    let overview: Bool?
    let entries: [Entry]
    let largeFiles: [LargeFile]?
    let totalSize: Int64

    struct Entry: Decodable, Identifiable {
        let name: String
        let path: String
        let size: Int64
        let isDir: Bool
        let cleanable: Bool?
        var id: String { path }

        enum CodingKeys: String, CodingKey {
            case name, path, size, cleanable
            case isDir = "is_dir"
        }
    }

    struct LargeFile: Decodable, Identifiable {
        let name: String
        let path: String
        let size: Int64
        var id: String { path }
    }

    enum CodingKeys: String, CodingKey {
        case path, overview, entries
        case largeFiles = "large_files"
        case totalSize = "total_size"
    }
}

struct AnalyzeView: View {
    @Environment(SCEngine.self) private var engine
    /// Folders opened so far; empty means the machine-wide overview.
    @State private var trail: [String] = []
    @State private var report: DiskReport?
    @State private var loading = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScreenHeader(section: .analyze, detail: trail.last ?? "Visão geral do Mac")

            HStack {
                Button {
                    trail.removeLast()
                    Task { await load() }
                } label: {
                    Label("Voltar", systemImage: "chevron.left")
                }
                .disabled(trail.isEmpty || loading)
                Button {
                    Task { await load() }
                } label: {
                    Label("Atualizar", systemImage: "arrow.clockwise")
                }
                .disabled(loading)
                Spacer()
                if let report {
                    Text("Total: \(ByteFormat.string(report.totalSize))")
                        .font(.headline)
                }
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }

            Card {
                if loading {
                    ProgressView("Analisando o uso do disco...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let report, !report.entries.isEmpty {
                    let biggest = max(report.entries.map(\.size).max() ?? 1, 1)
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(report.entries.sorted { $0.size > $1.size }) { entry in
                                EntryRow(entry: entry, fraction: Double(entry.size) / Double(biggest)) {
                                    guard entry.isDir else { return }
                                    trail.append(entry.path)
                                    Task { await load() }
                                }
                            }
                        }
                    }
                } else {
                    Text("Nada encontrado aqui.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)

            Text("Para apagar itens com segurança, use o Analisar no Terminal (botão abaixo), que move para a Lixeira.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Button {
                engine.openInTerminal(["analyze"] + (trail.last.map { [$0] } ?? []))
            } label: {
                Label("Abrir no Terminal", systemImage: "terminal")
            }
        }
        .padding(28)
        .task { if report == nil { await load() } }
    }

    private func load() async {
        loading = true
        errorText = nil
        do {
            report = try await engine.json(DiskReport.self, ["analyze", "--json"] + (trail.last.map { [$0] } ?? []))
        } catch {
            errorText = "Não foi possível analisar: \(error.localizedDescription)"
        }
        loading = false
    }
}

private struct EntryRow: View {
    let entry: DiskReport.Entry
    let fraction: Double
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: entry.isDir ? "folder.fill" : "doc.fill")
                    .foregroundStyle(entry.isDir ? AppSection.analyze.tint : .secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.name).lineLimit(1)
                        if entry.cleanable == true {
                            Text("limpável")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.green.opacity(0.18), in: Capsule())
                                .foregroundStyle(.green)
                        }
                        Spacer()
                        Text(ByteFormat.string(entry.size))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        Capsule()
                            .fill(AppSection.analyze.tint.gradient)
                            .frame(width: max(4, geo.size.width * fraction))
                    }
                    .frame(height: 6)
                }
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
                    .opacity(entry.isDir ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }
}
