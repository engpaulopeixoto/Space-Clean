import AppKit
import SwiftUI

/// `sc analyze --json [path]`.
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

@Observable
final class AnalyzeModel {
    /// Folders opened so far; empty means the whole-disk overview.
    private(set) var trail: [String] = []
    private(set) var report: DiskReport?
    private(set) var loading = false
    var errorText: String?
    var showFiles = false
    private var cache: [String: DiskReport] = [:]

    var title: String {
        guard let path = trail.last else { return "Disco inteiro" }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    @MainActor
    func open(_ path: String, engine: SCEngine) async {
        trail.append(path)
        await load(engine: engine)
    }

    @MainActor
    func back(engine: SCEngine) async {
        guard !trail.isEmpty else { return }
        trail.removeLast()
        await load(engine: engine)
    }

    @MainActor
    func load(engine: SCEngine, force: Bool = false) async {
        let key = trail.last ?? "/"
        if !force, let cached = cache[key] {
            report = cached
            return
        }
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            let result = try await engine.json(DiskReport.self, ["analyze", "--json"] + (trail.last.map { [$0] } ?? []))
            cache[key] = result
            if key == (trail.last ?? "/") { report = result }
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct AnalyzeView: View {
    @Bindable var model: AnalyzeModel
    @Environment(SCEngine.self) private var engine
    @State private var hovered: String?

    private var entries: [DiskReport.Entry] {
        (model.report?.entries ?? []).filter { $0.size > 0 }.sorted { $0.size > $1.size }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            sidePanel.frame(width: 300)
            VStack(spacing: 10) {
                header
                mapArea
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .padding(.top, 4)
        .task {
            if model.report == nil { await model.load(engine: engine) }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                Task { await model.back(engine: engine) }
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(GlassIconButtonStyle(size: 32))
            .disabled(model.trail.isEmpty || model.loading)
            .opacity(model.trail.isEmpty ? 0.35 : 1)

            Text(model.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if let report = model.report {
                Text("Total \(ByteFormat.string(report.totalSize))")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
            }
            Button {
                engine.openInTerminal(["analyze"] + (model.trail.last.map { [$0] } ?? []))
            } label: {
                Label("Terminal", systemImage: "terminal")
            }
            .buttonStyle(ChipButtonStyle(active: true))
            .help("Abrir o Analisar no Terminal, onde dá para mover itens para a Lixeira com segurança")
            Button {
                Task { await model.load(engine: engine, force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(GlassIconButtonStyle(size: 32))
            .disabled(model.loading)
        }
    }

    @ViewBuilder
    private var mapArea: some View {
        if model.loading {
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text("Medindo pastas...").foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassSurface(RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous))
        } else if let error = model.errorText {
            FailureView(message: error) { Task { await model.load(engine: engine, force: true) } }
        } else {
            Treemap(entries: Array(entries.prefix(40)), hovered: $hovered) { entry in
                if entry.isDir { Task { await model.open(entry.path, engine: engine) } }
            }
        }
    }

    private var sidePanel: some View {
        VStack(spacing: 0) {
            PlanetView(style: .gas, size: 150)
            if let report = model.report {
                Text("\(entries.count) itens · \(ByteFormat.string(report.totalSize))")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                Text(" ").font(.system(size: 14))
            }

            HStack(spacing: 4) {
                Button("Pastas") { model.showFiles = false }
                    .buttonStyle(ChipButtonStyle(active: !model.showFiles))
                Button("Maiores arquivos") { model.showFiles = true }
                    .buttonStyle(ChipButtonStyle(active: model.showFiles))
            }
            .padding(4)
            .environment(\.insideGlassPanel, true)
            .glassSurface(Capsule())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 18)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: 2) {
                    if model.showFiles {
                        let files = model.report?.largeFiles ?? []
                        if files.isEmpty {
                            Text("Nenhum arquivo grande aqui.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.5))
                                .padding(.top, 12)
                        }
                        ForEach(files) { file in
                            PathRow(icon: "doc", name: file.name, detail: ByteFormat.string(file.size), path: file.path, highlighted: hovered == file.path, isDir: false) {}
                        }
                    } else {
                        let total = max(model.report?.totalSize ?? 1, 1)
                        ForEach(entries) { entry in
                            let share = Double(entry.size) / Double(total)
                            PathRow(
                                icon: entry.isDir ? "folder" : "doc",
                                name: entry.name,
                                detail: "\(ByteFormat.string(entry.size)) · \(Self.percent(share))" + (entry.cleanable == true ? " · limpável" : ""),
                                path: entry.path,
                                highlighted: hovered == entry.path,
                                isDir: entry.isDir
                            ) {
                                if entry.isDir { Task { await model.open(entry.path, engine: engine) } }
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)

            Text("Para apagar com segurança, use o botão Terminal: lá os itens vão para a Lixeira.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.top, 8)
        }
    }

    static func percent(_ share: Double) -> String {
        share < 0.01 ? "<1%" : "\(Int((share * 100).rounded()))%"
    }
}

private struct PathRow: View {
    let icon: String
    let name: String
    let detail: String
    let path: String
    let highlighted: Bool
    let isDir: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                if isDir {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: GlassRadius.row, style: .continuous)
                    .fill(.white.opacity(highlighted || hovering ? 0.09 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Mostrar no Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
    }
}

/// Squarified treemap: each block's area is its share of the folder.
private struct Treemap: View {
    let entries: [DiskReport.Entry]
    @Binding var hovered: String?
    let open: (DiskReport.Entry) -> Void

    /// Quiet tones of the accent, darker as the blocks get smaller.
    private static let palette: [UInt32] = [0x3E5F96, 0x35527F, 0x2F4770, 0x2A3F62, 0x263856, 0x22324C, 0x1F2D44, 0x1C293D]

    var body: some View {
        GeometryReader { proxy in
            let rects = TreemapLayout.squarify(entries.map { Double($0.size) }, in: CGRect(origin: .zero, size: proxy.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    let rect = rects[index].insetBy(dx: 2, dy: 2)
                    if rect.width > 1, rect.height > 1 {
                        tile(entry, index: index, size: rect.size)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: entries.map(\.id))
    }

    private func tile(_ entry: DiskReport.Entry, index: Int, size: CGSize) -> some View {
        let color = Color(hex: Self.palette[index % Self.palette.count])
        let isHovered = hovered == entry.path
        return Button {
            open(entry)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(color.opacity(isHovered ? 0.95 : 0.75))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(isHovered ? 0.5 : 0.08), lineWidth: 1)
                if size.width > 80, size.height > 38 {
                    VStack(spacing: 2) {
                        Label(entry.name, systemImage: entry.isDir ? "folder" : "doc")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(ByteFormat.string(entry.size))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .opacity(0.8)
                    }
                    .foregroundStyle(.white)
                    .padding(6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? entry.path : (hovered == entry.path ? nil : hovered) }
        .help("\(entry.name) · \(ByteFormat.string(entry.size))")
        .contextMenu {
            Button("Mostrar no Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
            }
        }
    }
}

enum TreemapLayout {
    static func squarify(_ values: [Double], in rect: CGRect) -> [CGRect] {
        var result = Array(repeating: CGRect.zero, count: values.count)
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }
        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { $0 * scale }
        var remaining = rect
        var i = 0
        while i < areas.count {
            let side = Double(min(remaining.width, remaining.height))
            var row = [i]
            var j = i + 1
            while j < areas.count, worst(row.map { areas[$0] } + [areas[j]], side) <= worst(row.map { areas[$0] }, side) {
                row.append(j)
                j += 1
            }
            let rowArea = row.reduce(0.0) { $0 + areas[$1] }
            if remaining.width >= remaining.height {
                let width = CGFloat(rowArea / Double(max(remaining.height, 1)))
                var y = remaining.minY
                for k in row {
                    let height = CGFloat(areas[k]) / max(width, 0.001)
                    result[k] = CGRect(x: remaining.minX, y: y, width: width, height: height)
                    y += height
                }
                remaining = CGRect(x: remaining.minX + width, y: remaining.minY, width: max(0, remaining.width - width), height: remaining.height)
            } else {
                let height = CGFloat(rowArea / Double(max(remaining.width, 1)))
                var x = remaining.minX
                for k in row {
                    let width = CGFloat(areas[k]) / max(height, 0.001)
                    result[k] = CGRect(x: x, y: remaining.minY, width: width, height: height)
                    x += width
                }
                remaining = CGRect(x: remaining.minX, y: remaining.minY + height, width: remaining.width, height: max(0, remaining.height - height))
            }
            i = j
        }
        return result
    }

    /// Worst aspect ratio in a row laid along a side of the given length.
    private static func worst(_ row: [Double], _ side: Double) -> Double {
        let sum = row.reduce(0, +)
        guard sum > 0, side > 0, let maxArea = row.max(), let minArea = row.min(), minArea > 0 else { return .infinity }
        return max(side * side * maxArea / (sum * sum), sum * sum / (side * side * minArea))
    }
}
