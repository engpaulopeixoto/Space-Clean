import SwiftUI

/// Leftovers of apps that are already gone: apps just dragged to the Trash
/// (from the folder watcher) and older leftovers found by `OrphanScanner`.
@Observable
final class LeftoversModel {
    private(set) var items: [Residue] = []
    private(set) var scanning = false
    private(set) var scanned = false
    private(set) var note = ""
    var selection = Set<String>()

    func scan() {
        scanning = true
        note = ""
        Task { @MainActor in
            let found = await Task.detached { OrphanScanner.scan() }.value
            items = found
            selection = Set(found.filter(\.preselected).map(\.id))
            scanning = false
            scanned = true
        }
    }

    func trashSelected() {
        let chosen = items.filter { selection.contains($0.id) && $0.trashable }
        guard !chosen.isEmpty else { return }
        scanning = true
        Task { @MainActor in
            let outcome = await Task.detached { ResidueScanner.trash(chosen) }.value
            let message = ResidueText.outcome(moved: outcome.moved.count, failed: outcome.failed.map(\.1))
            scan()
            note = message
        }
    }

    var selectedCount: Int { items.filter { selection.contains($0.id) }.count }
}

struct LeftoversView: View {
    @Bindable var model: LeftoversModel
    @Bindable var watcher = AppWatcher.shared
    let tabPicker: AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                tabPicker
                Spacer()
                Button {
                    model.scan()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(GlassIconButtonStyle(size: 32))
                .disabled(model.scanning)
                .help("Procurar de novo")
            }
            .padding(.horizontal, 28)
            .padding(.top, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !watcher.pending.isEmpty { recentCard }
                    oldCard
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 20)
            }
        }
        .task { if !model.scanned { model.scan() } }
    }

    private var recentCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Apps removidos agora há pouco", systemImage: "trash")
                    .font(.system(size: 14, weight: .semibold))
                Text(watcher.pending.map(\.name).joined(separator: ", ") + " saíram da pasta Aplicativos e deixaram arquivos para trás.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                ResidueListView(
                    residues: watcher.pending.flatMap(\.residues),
                    selection: $watcher.selection,
                    checking: watcher.working,
                    note: watcher.note,
                    maxHeight: 220,
                    onTrash: watcher.trashSelected
                )
                HStack {
                    Spacer()
                    Button("Ignorar") { watcher.pending.forEach(watcher.dismiss) }
                        .buttonStyle(ChipButtonStyle())
                }
            }
        }
    }

    private var oldCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Restos de apps que já saíram do Mac", systemImage: "archivebox")
                    .font(.system(size: 14, weight: .semibold))
                Text("Pastas, preferências e caches com o identificador de um app que não está mais instalado. Só vêm marcados os que ninguém usa há mais de 30 dias e que não são de um fabricante com outro app instalado.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
                ResidueListView(
                    residues: model.items,
                    selection: $model.selection,
                    checking: model.scanning,
                    note: model.note,
                    maxHeight: 360,
                    emptyText: "Nenhum resto de app removido encontrado.",
                    onTrash: model.trashSelected
                )
            }
        }
    }
}
