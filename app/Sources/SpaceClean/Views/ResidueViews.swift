import AppKit
import SwiftUI

enum ResidueText {
    static func outcome(moved: Int, failed: [String]) -> String {
        let movedText = moved == 1 ? "1 item foi removido" : "\(moved) itens foram removidos"
        guard let first = failed.first else { return "\(movedText) (estão na Lixeira)." }
        return "\(movedText); \(failed.count) não: \(first)"
    }
}

/// A list of leftovers with a checkbox each, the reason it was found, a
/// Finder button and one action that removes the chosen ones.
struct ResidueListView: View {
    let residues: [Residue]
    @Binding var selection: Set<String>
    var checking = false
    var note = ""
    var maxHeight: CGFloat = 180
    var emptyText = "Nenhum resíduo encontrado."
    let onTrash: () -> Void

    var body: some View {
        if checking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Procurando resíduos...").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        } else if residues.isEmpty {
            Label(note.isEmpty ? emptyText : "\(note) Nada mais restou.", systemImage: "sparkles")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.green)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(residues.count == 1 ? "Ainda resta 1 item" : "Ainda restam \(residues.count) itens")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Button("Marcar todos") { selection = Set(residues.filter(\.trashable).map(\.id)) }
                        .buttonStyle(.link)
                    Button("Desmarcar") { selection = [] }
                        .buttonStyle(.link)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(residues) { item in ResidueRow(item: item, selection: $selection) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .frame(maxHeight: maxHeight)
                .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                if !note.isEmpty {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Arquivos vão para a Lixeira; dá para recuperar de lá ou pelo Histórico.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Remover selecionados", action: onTrash)
                        .disabled(!residues.contains { selection.contains($0.id) && $0.trashable })
                }
            }
        }
    }
}

struct ResidueRow: View {
    let item: Residue
    @Binding var selection: Set<String>

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(
                get: { selection.contains(item.id) },
                set: { on in
                    if on { selection.insert(item.id) } else { selection.remove(item.id) }
                }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!item.trashable)
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 14)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.kind == .loginItem ? item.appName : PathText.tilde(item.path))
                    .font(.system(size: 11, design: item.kind == .loginItem ? .default : .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.note).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Spacer()
            if item.kind != .loginItem {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.borderless)
                .help("Mostrar no Finder")
            }
        }
    }

    private var icon: String {
        switch item.kind {
        case .ownID: "doc"
        case .shared: "person.2"
        case .byName: "textformat"
        case .system: "lock"
        case .loginItem: "power"
        }
    }
}
