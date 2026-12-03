import SwiftUI

struct InstalledApp: Decodable, Identifiable, Hashable {
    let name: String
    let bundleID: String
    let source: String
    let uninstallName: String
    let path: String
    let size: String

    var id: String { path }

    enum CodingKeys: String, CodingKey {
        case name, source, path, size
        case bundleID = "bundle_id"
        case uninstallName = "uninstall_name"
    }
}

struct UninstallView: View {
    @Environment(SCEngine.self) private var engine
    @State private var apps: [InstalledApp] = []
    @State private var selection = Set<InstalledApp.ID>()
    @State private var search = ""
    @State private var loading = false
    @State private var errorText: String?

    private var filtered: [InstalledApp] {
        guard !search.isEmpty else { return apps }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private var selectedApps: [InstalledApp] {
        apps.filter { selection.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScreenHeader(section: .uninstall, detail: apps.isEmpty ? nil : "\(apps.count) apps instalados")

            HStack {
                TextField("Buscar app", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                Button {
                    Task { await load() }
                } label: {
                    Label("Atualizar", systemImage: "arrow.clockwise")
                }
                .disabled(loading)
                Spacer()
                Button {
                    engine.openInTerminal(["uninstall"] + selectedApps.map(\.uninstallName))
                } label: {
                    Label(selection.isEmpty ? "Desinstalar" : "Desinstalar \(selection.count)", systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .tint(AppSection.uninstall.tint)
                .controlSize(.large)
                .disabled(selection.isEmpty)
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }

            Table(filtered, selection: $selection) {
                TableColumn("App") { app in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                            .resizable()
                            .frame(width: 22, height: 22)
                        Text(app.name)
                    }
                }
                TableColumn("Origem", value: \.source).width(90)
                TableColumn("Tamanho", value: \.size).width(90)
            }
            .overlay {
                if loading {
                    ProgressView("Verificando os apps instalados...")
                }
            }

            Text("Os apps e seus arquivos restantes são removidos no Terminal, depois de você revisar e confirmar a lista.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(28)
        .task { if apps.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        errorText = nil
        do {
            apps = try await engine.json([InstalledApp].self, ["uninstall", "--list"])
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch {
            errorText = "Não foi possível listar os apps: \(error.localizedDescription)"
        }
        loading = false
    }
}
