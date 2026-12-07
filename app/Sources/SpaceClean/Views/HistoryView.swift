import AppKit
import SwiftUI

/// `sc history --json`: the runs Space Clean made and each file it removed.
struct HistoryReport: Decodable {
    struct Session: Decodable, Identifiable {
        let command: String
        let startedAt: String?
        let endedAt: String?
        let items: Int?
        let size: String?
        let failedTasks: Int?
        var id: String { "\(command)|\(startedAt ?? "")|\(endedAt ?? "")" }

        enum CodingKeys: String, CodingKey {
            case command, items, size
            case startedAt = "started_at"
            case endedAt = "ended_at"
            case failedTasks = "failed_tasks"
        }
    }

    struct Deletion: Decodable, Identifiable, Hashable {
        let timestamp: String
        let mode: String
        let status: String
        let sizeKB: Int64?
        let path: String
        var id: String { "\(timestamp)|\(path)" }

        enum CodingKeys: String, CodingKey {
            case timestamp, mode, status, path
            case sizeKB = "size_kb"
        }
    }

    let sessions: [Session]
    let deletions: [Deletion]
}

/// Where a removed item sits in the Trash now, if it can be put back.
enum Restore {
    static func trashedCopy(of original: String, home: String = NSHomeDirectory()) -> String? {
        let fm = FileManager.default
        guard !ResidueScanner.exists(original) else { return nil }
        if let indexed = TrashIndex.load(home: home)[original], fm.fileExists(atPath: indexed) { return indexed }
        let candidate = "\(home)/.Trash/\((original as NSString).lastPathComponent)"
        return fm.fileExists(atPath: candidate) ? candidate : nil
    }

    /// Moves the item back to where it was. Nothing is overwritten.
    static func putBack(_ original: String, from trashed: String) -> String? {
        let fm = FileManager.default
        guard !ResidueScanner.exists(original) else { return "Já existe um item nesse lugar." }
        do {
            try fm.createDirectory(atPath: (original as NSString).deletingLastPathComponent,
                                   withIntermediateDirectories: true)
            try fm.moveItem(atPath: trashed, toPath: original)
            TrashIndex.forget(original: original)
            OperationsLog.append("RESTORED", original, "devolvido da Lixeira pelo app")
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

@Observable
final class HistoryModel {
    private(set) var report: HistoryReport?
    private(set) var loading = false
    private(set) var restorable: [String: String] = [:]
    var errorText: String?
    var message = ""
    var showOnlyRestorable = false

    @MainActor
    func load(engine: SCEngine) async {
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            let result = try await engine.json(HistoryReport.self, ["history", "--json", "--limit", "200"])
            report = result
            let paths = result.deletions.filter { $0.mode == "trash" && $0.status == "ok" }.map(\.path)
            restorable = await Task.detached {
                var map: [String: String] = [:]
                for path in Set(paths) {
                    if let copy = Restore.trashedCopy(of: path) { map[path] = copy }
                }
                return map
            }.value
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    func restore(_ deletion: HistoryReport.Deletion, engine: SCEngine) async {
        guard let copy = restorable[deletion.path] else { return }
        if let problem = Restore.putBack(deletion.path, from: copy) {
            message = "Não deu para restaurar: \(problem)"
        } else {
            message = "\(PathText.tilde(deletion.path)) voltou para o lugar."
            await load(engine: engine)
        }
    }
}

struct HistoryView: View {
    @Bindable var model: HistoryModel
    @Environment(SCEngine.self) private var engine

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            sessions.frame(width: 340)
            deletions
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .padding(.top, 4)
        .task { if model.report == nil { await model.load(engine: engine) } }
    }

    private var sessions: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Execuções").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button {
                        Task { await model.load(engine: engine) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(GlassIconButtonStyle(size: 28))
                    .disabled(model.loading)
                }
                if let error = model.errorText {
                    Text(error).font(.system(size: 12)).foregroundStyle(.red)
                } else if model.loading && model.report == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                } else if (model.report?.sessions ?? []).isEmpty {
                    Text("Nada registrado ainda.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(model.report?.sessions ?? []) { session in sessionRow(session) }
                        }
                    }
                }
            }
        }
    }

    private func sessionRow(_ session: HistoryReport.Session) -> some View {
        HStack(spacing: 10) {
            Image(systemName: Self.icon(session.command))
                .font(.system(size: 13))
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.08), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(session.command)).font(.system(size: 12.5, weight: .semibold))
                Text(session.startedAt ?? "–").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let size = session.size, size != "0B" {
                    Text(size).font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                if let items = session.items, items > 0 {
                    Text(items == 1 ? "1 item" : "\(items) itens").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }
                if let failed = session.failedTasks, failed > 0 {
                    Text("\(failed) com erro").font(.system(size: 11)).foregroundStyle(Color(hex: 0xF5C26B))
                }
            }
        }
        .padding(8)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var visibleDeletions: [HistoryReport.Deletion] {
        let all = model.report?.deletions ?? []
        return model.showOnlyRestorable ? all.filter { model.restorable[$0.path] != nil } : all
    }

    private var deletions: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Itens removidos").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Toggle("Só os que dá para restaurar", isOn: $model.showOnlyRestorable)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 12))
                    Button("Abrir a Lixeira") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
                    }
                    .buttonStyle(ChipButtonStyle())
                }
                if !model.message.isEmpty {
                    Text(model.message).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                }
                if visibleDeletions.isEmpty {
                    Text(model.loading ? "Lendo..." : "Nenhum item.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(visibleDeletions) { deletion in deletionRow(deletion) }
                        }
                    }
                }
                Text("Restaurar devolve o item da Lixeira para onde ele estava. Itens apagados de vez ou já esvaziados da Lixeira não voltam.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    private func deletionRow(_ deletion: HistoryReport.Deletion) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(PathText.tilde(deletion.path))
                    .font(.system(size: 11.5, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(Self.date(deletion.timestamp))
                    Text("·")
                    Text(Self.mode(deletion))
                    if let kb = deletion.sizeKB, kb > 0 {
                        Text("·")
                        Text(ByteFormat.string(kb * 1024))
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            if model.restorable[deletion.path] != nil {
                Button("Restaurar") { Task { await model.restore(deletion, engine: engine) } }
                    .buttonStyle(ChipButtonStyle(active: true))
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    static func title(_ command: String) -> String {
        switch command {
        case "clean": "Limpeza"
        case "uninstall": "Desinstalação"
        case "optimize": "Otimização"
        case "purge": "Artefatos de projetos"
        case "installer": "Instaladores"
        case "analyze": "Analisar"
        case "slim": "Apps mais leves"
        default: command.hasSuffix("-dry-run") ? "Prévia: \(title(String(command.dropLast(8))))" : command
        }
    }

    static func icon(_ command: String) -> String {
        switch command {
        case "clean": "sparkles"
        case "uninstall": "trash"
        case "optimize": "bolt"
        case "purge": "folder.badge.minus"
        case "installer": "shippingbox"
        default: "clock"
        }
    }

    static func mode(_ deletion: HistoryReport.Deletion) -> String {
        guard deletion.status == "ok" else { return "não removido (\(deletion.status))" }
        return deletion.mode == "trash" ? "na Lixeira" : "apagado de vez"
    }

    /// "2026-12-07T18:19:32-0300" -> "07/12/2026 18:19".
    static func date(_ stamp: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        guard let date = parser.date(from: stamp) else { return stamp }
        let out = DateFormatter()
        out.locale = Locale(identifier: "pt_BR")
        out.dateStyle = .short
        out.timeStyle = .short
        return out.string(from: date)
    }
}
