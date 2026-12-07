import SwiftUI

struct ContentView: View {
    @Environment(SCEngine.self) private var engine
    @State private var section: AppSection = .initial
    // Screen state lives here so results survive switching tabs.
    @State private var clean = ScanModel()
    @State private var cleanRun = CleanRunModel()
    @State private var optimize = OptimizeModel()
    @State private var apps = AppsModel()
    @State private var analyze = AnalyzeModel()
    @State private var history = HistoryModel()
    @State private var analyzeExtras = AnalyzeExtras()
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
                RemovedAppsBanner {
                    apps.tab = .leftovers
                    section = .apps
                }

                Group {
                    if engine.executableURL == nil {
                        MissingCLIView()
                    } else {
                        switch section {
                        case .clean: CleanView(model: clean, run: cleanRun)
                        case .apps: AppsView(model: apps)
                        case .optimize: OptimizeView(model: optimize)
                        case .analyze: AnalyzeScreen(model: analyze, extras: analyzeExtras)
                        case .status: StatusView()
                        case .history: HistoryView(model: history)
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
        .environment(\.sectionAccent, section.accent)
        .tracksWindowVisibility()
        .animation(.easeInOut(duration: 0.25), value: section)
        .onAppear(perform: takeRequestedSection)
        .onChange(of: requestedSection) { takeRequestedSection() }
    }
}

extension ContentView {
    fileprivate func takeRequestedSection() {
        // "leftovers" is the Resíduos tab inside Apps (menu bar, notifications).
        if requestedSection == "leftovers" {
            apps.tab = .leftovers
            section = .apps
            requestedSection = ""
            return
        }
        guard let wanted = AppSection(rawValue: requestedSection) else { return }
        section = wanted
        requestedSection = ""
    }
}

/// Floating Liquid Glass tab bar, centered, with the logo menu on its left and
/// the command-line status on the right of the window. The selected tab is a
/// light pill that slides between the tabs.
private struct TopBar: View {
    @Binding var section: AppSection
    @Namespace private var pill

    var body: some View {
        ZStack {
            HStack(spacing: 2) {
                LogoMenu()
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, item in
                    let selected = section == item
                    Button {
                        withAnimation(.spring(duration: 0.4, bounce: 0.25)) { section = item }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(selected ? .white : .white.opacity(0.7))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background {
                                if selected {
                                    Capsule()
                                        .fill(.white.opacity(0.16))
                                        .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
                                        .matchedGeometryEffect(id: "pill", in: pill)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
            }
            .padding(5)
            .glassSurface(Capsule(), interactive: true)

            HStack {
                Spacer()
                CLIBadge()
            }
            .padding(.trailing, 20)
        }
        .frame(height: 54)
    }
}

private struct LogoMenu: View {
    @Environment(SCEngine.self) private var engine
    @Environment(Permissions.self) private var permissions

    var body: some View {
        Menu {
            Button("Histórico") { UserDefaults.standard.set(AppSection.history.rawValue, forKey: "requestedSection") }
            SettingsLink { Text("Ajustes…") }
            Button("Abrir o Space Clean no Terminal") { engine.openInTerminal([]) }
            if !permissions.touchIDForSudo {
                Button("Usar Touch ID no lugar da senha") { engine.openInTerminal(["touchid"]) }
            }
            Button(permissions.fullDiskAccess ? "Acesso Total ao Disco: ativo" : "Dar Acesso Total ao Disco…") {
                permissions.openFullDiskAccessSettings()
            }
            Divider()
            Button("Buscar atualizações do app") {
                Task { await AppVersionCheck.shared.checkAndReport() }
            }
            Button("Atualizar a ferramenta de linha de comando") { engine.openInTerminal(["update"]) }
            Button("Sobre o Space Clean") {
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
        .help("Menu do Space Clean")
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
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassSurface(Capsule())
        .help(engine.executableURL?.path ?? "Instale o Space Clean com ./install.sh")
    }
}

private struct MissingCLIView: View {
    var body: some View {
        VStack(spacing: 16) {
            PlanetView(style: .moon, size: 200)
            Text("Space Clean não encontrado")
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
                    Text("Assim o macOS para de pedir permissão pasta por pasta. Ative o Space Clean (e o Terminal) em Ajustes › Privacidade e Segurança.")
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
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassSurface(RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous), tint: Color(hex: 0xF5C26B).opacity(0.12))
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .padding(.bottom, 6)
        }
    }
}

/// Shown when an app left the Applications folder outside Space Clean and
/// left files behind (see AppWatcher).
private struct RemovedAppsBanner: View {
    let open: () -> Void
    @State private var watcher = AppWatcher.shared

    var body: some View {
        if !watcher.pending.isEmpty {
            let count = watcher.pending.reduce(0) { $0 + $1.residues.count }
            HStack(spacing: 12) {
                Image(systemName: "trash.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(watcher.pending.count == 1
                        ? "\(watcher.pending[0].name) foi removido e deixou \(count) \(count == 1 ? "item" : "itens")"
                        : "\(watcher.pending.count) apps foram removidos e deixaram \(count) itens")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Revise e limpe o que sobrou deles.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer(minLength: 8)
                Button("Ver resíduos", action: open)
                    .buttonStyle(ChipButtonStyle(active: true))
                Button("Ignorar") { watcher.pending.forEach(watcher.dismiss) }
                    .buttonStyle(ChipButtonStyle())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassSurface(RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous))
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .padding(.bottom, 6)
        }
    }
}
