import SwiftUI

struct ContentView: View {
    @Environment(SCEngine.self) private var engine
    @State private var section: AppSection = .initial
    // Screen state lives here so results survive switching tabs.
    @State private var clean = ScanModel()
    @State private var cleanRun = CleanRunModel()
    @State private var optimize = ScanModel()
    @State private var optimizeRun = CleanRunModel()
    @State private var apps = AppsModel()
    @State private var analyze = AnalyzeModel()
    /// Set by the menu bar panel ("Limpar") to bring a section forward.
    @AppStorage("requestedSection") private var requestedSection = ""

    var body: some View {
        ZStack(alignment: .top) {
            SpaceBackdrop(section: section)

            VStack(spacing: 0) {
                TopBar(section: $section)
                    .padding(.top, 12)
                    .padding(.bottom, 6)

                FullDiskAccessBanner()

                Group {
                    if engine.executableURL == nil {
                        MissingCLIView()
                    } else {
                        switch section {
                        case .clean: CleanView(model: clean, run: cleanRun)
                        case .apps: AppsView(model: apps)
                        case .optimize: OptimizeView(model: optimize, run: optimizeRun)
                        case .analyze: AnalyzeView(model: analyze)
                        case .status: StatusView()
                        }
                    }
                }
                // minHeight 0 matters: without it the window takes the screen's
                // minimum height (wrapped text at its narrowest width) and grows
                // taller than itself, showing only a blank middle.
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .transition(.opacity)
                .id(section)
            }
        }
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.25), value: section)
        .onAppear(perform: takeRequestedSection)
        .onChange(of: requestedSection) { takeRequestedSection() }
    }
}

extension ContentView {
    fileprivate func takeRequestedSection() {
        guard let wanted = AppSection(rawValue: requestedSection) else { return }
        section = wanted
        requestedSection = ""
    }
}

/// Centered tab bar in a capsule, with the logo menu on its left and the
/// command-line status on the right of the window.
private struct TopBar: View {
    @Binding var section: AppSection
    @Namespace private var pill

    var body: some View {
        ZStack {
            HStack(spacing: 2) {
                LogoMenu()
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, item in
                    Button {
                        withAnimation(.spring(duration: 0.35)) { section = item }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(section == item ? Color.black.opacity(0.85) : .white.opacity(0.72))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background {
                                if section == item {
                                    Capsule().fill(.white).matchedGeometryEffect(id: "pill", in: pill)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
            }
            .padding(5)
            .background(.white.opacity(0.07), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.08)))

            HStack {
                Spacer()
                CLIBadge()
            }
            .padding(.trailing, 20)
        }
        .frame(height: 50)
    }
}

private struct LogoMenu: View {
    @Environment(SCEngine.self) private var engine
    @Environment(Permissions.self) private var permissions

    var body: some View {
        Menu {
            Button("Histórico de limpezas") { engine.openInTerminal(["history"]) }
            Button("Abrir o Space-Clean no Terminal") { engine.openInTerminal([]) }
            if !permissions.touchIDForSudo {
                Button("Usar Touch ID no lugar da senha") { engine.openInTerminal(["touchid"]) }
            }
            Button(permissions.fullDiskAccess ? "Acesso Total ao Disco: ativo" : "Dar Acesso Total ao Disco…") {
                permissions.openFullDiskAccessSettings()
            }
            Divider()
            Button("Buscar atualizações") { engine.openInTerminal(["update"]) }
            Button("Sobre o Space-Clean") {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.orderFrontStandardAboutPanel(nil)
            }
        } label: {
            LogoView(size: 30, shadow: false)
                .padding(.horizontal, 4)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Menu do Space-Clean")
    }
}

private struct CLIBadge: View {
    @Environment(SCEngine.self) private var engine

    var body: some View {
        let ready = engine.executableURL != nil
        HStack(spacing: 6) {
            Circle().fill(ready ? Color(hex: 0x5FD38D) : .red).frame(width: 7, height: 7)
            Text(ready ? "CLI conectado" : "CLI não encontrado")
                .font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.8))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(.white.opacity(0.07), in: Capsule())
        .help(engine.executableURL?.path ?? "Instale o Space-Clean com ./install.sh")
    }
}

private struct MissingCLIView: View {
    var body: some View {
        VStack(spacing: 16) {
            PlanetView(style: .moon, size: 200)
            Text("Space-Clean não encontrado")
                .font(.system(size: 22, weight: .bold))
            Text("O app usa o comando `spaceclean` por baixo. Instale-o rodando `./install.sh` na pasta do projeto, ou defina a variável SPACECLEAN_PATH com o caminho do executável.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.65))
                .frame(maxWidth: 460)
        }
        .padding(40)
    }
}

/// Asks once for Full Disk Access, the macOS permission that stops the
/// folder-by-folder prompts. Hidden once granted or dismissed.
private struct FullDiskAccessBanner: View {
    @Environment(Permissions.self) private var permissions
    @AppStorage("fdaBannerDismissed") private var dismissed = false

    var body: some View {
        if !permissions.fullDiskAccess && !dismissed {
            HStack(spacing: 12) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.system(size: 16))
                    .foregroundStyle(Color(hex: 0xF5C26B))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dê o Acesso Total ao Disco uma vez")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Assim o macOS para de pedir permissão pasta por pasta. Ative o Space-Clean (e o Terminal) em Ajustes › Privacidade e Segurança.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Abrir Ajustes") { permissions.openFullDiskAccessSettings() }
                    .buttonStyle(ChipButtonStyle(active: true))
                Button("Agora não") { dismissed = true }
                    .buttonStyle(ChipButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08)))
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .padding(.bottom, 6)
        }
    }
}
