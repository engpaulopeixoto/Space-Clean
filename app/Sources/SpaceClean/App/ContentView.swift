import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case clean, uninstall, optimize, analyze, status

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clean: "Limpar"
        case .uninstall: "Desinstalar"
        case .optimize: "Otimizar"
        case .analyze: "Analisar"
        case .status: "Status"
        }
    }

    var subtitle: String {
        switch self {
        case .clean: "Liberar espaço em disco"
        case .uninstall: "Remover apps por completo"
        case .optimize: "Atualizar caches e serviços"
        case .analyze: "Explorar o uso do disco"
        case .status: "Saúde do sistema"
        }
    }

    var symbol: String {
        switch self {
        case .clean: "sparkles"
        case .uninstall: "trash"
        case .optimize: "bolt.horizontal"
        case .analyze: "chart.pie"
        case .status: "waveform.path.ecg"
        }
    }

    var tint: Color {
        switch self {
        case .clean: Brand.accent
        case .uninstall: .pink
        case .optimize: .orange
        case .analyze: .teal
        case .status: .green
        }
    }
}

struct ContentView: View {
    @Environment(SCEngine.self) private var engine
    @State private var selection: AppSection? = .clean

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 260)
        } detail: {
            Group {
                if engine.executableURL == nil {
                    MissingCLIView()
                } else {
                    switch selection ?? .clean {
                    case .clean: CleanView()
                    case .uninstall: UninstallView()
                    case .optimize: OptimizeView()
                    case .analyze: AnalyzeView()
                    case .status: StatusView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Brand.background)
        }
    }
}

private struct Sidebar: View {
    @Binding var selection: AppSection?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                LogoView(size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Space-Clean").font(.headline)
                    Text("Seu Mac leve e rápido")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 28)
            .padding(.bottom, 16)

            List(AppSection.allCases, selection: $selection) { section in
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(section.title)
                        Text(section.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: section.symbol)
                        .foregroundStyle(section.tint)
                }
                .padding(.vertical, 3)
                .tag(section)
            }
            .listStyle(.sidebar)
        }
    }
}

private struct MissingCLIView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Space-Clean não encontrado", systemImage: "terminal")
        } description: {
            Text("O app usa o comando `spaceclean` por baixo. Instale-o rodando `./install.sh` na pasta do projeto, ou defina a variável SPACECLEAN_PATH com o caminho do executável.")
        }
    }
}
