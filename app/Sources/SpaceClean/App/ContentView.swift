import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case clean, uninstall, optimize, analyze, status

    var id: String { rawValue }

    /// SPACECLEAN_SECTION=status (etc.) opens on that screen; a development aid.
    static var initial: AppSection {
        ProcessInfo.processInfo.environment["SPACECLEAN_SECTION"].flatMap(AppSection.init(rawValue:)) ?? .clean
    }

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
    @State private var selection: AppSection? = AppSection.initial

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
            // minHeight 0 matters: without it the split view takes the detail's
            // minimum height (wrapped text at its narrowest width, ~2800 pt),
            // grows taller than the window and shows only a blank middle.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .background(Brand.background)
            .navigationSplitViewColumnWidth(min: 560, ideal: 700)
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
