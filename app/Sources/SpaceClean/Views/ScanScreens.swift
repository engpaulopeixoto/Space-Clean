import SwiftUI

// MARK: - Limpar

struct CleanView: View {
    @Bindable var model: ScanModel
    @Environment(SCEngine.self) private var engine

    var body: some View {
        switch model.phase {
        case .idle where ProcessInfo.processInfo.environment["SPACECLEAN_AUTOSCAN"] == "1":
            // Development aid: start the preview at once (for screenshots).
            Color.clear.onAppear { model.start(engine: engine, command: "clean") }
        case .idle:
            Hero(planet: .ocean, ring: true,
                 title: "Espaço de sobra para o que importa",
                 message: "Encontra caches, logs, arquivos temporários e restos de apps que só ocupam espaço. Nesta etapa nada é apagado.") {
                Button("Analisar") { model.start(engine: engine, command: "clean") }
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        case .scanning:
            ScanningView(planet: .ocean, ring: true, model: model, showBytes: true)
        case .done where model.filledSections.isEmpty:
            Hero(planet: .ocean, ring: true,
                 title: "Tudo limpo",
                 message: "Não há nada para liberar agora.") {
                Button("Analisar de novo") { model.start(engine: engine, command: "clean") }
                    .buttonStyle(PillButtonStyle(prominent: false))
            }
        case .done:
            ResultsLayout(model: model, showBytes: true) {
                PlanetView(style: .ocean, size: 220, ring: true).frame(height: 160)
                Text(ByteFormat.string(model.totalBytes))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                Text("\(model.itemCount) itens podem ser liberados")
                    .foregroundStyle(.white.opacity(0.65))
                VStack(spacing: 10) {
                    Button("Limpar agora") { engine.openInTerminal(["clean"]) }
                        .buttonStyle(PillButtonStyle())
                    Button("Analisar de novo") { model.start(engine: engine, command: "clean") }
                        .buttonStyle(PillButtonStyle(prominent: false))
                }
                .padding(.top, 10)
                Text("A limpeza abre no Terminal, onde você confirma e digita a senha de administrador se for preciso. O que vai para a Lixeira pode ser recuperado.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                if model.needsAdmin {
                    AdminPreviewCard()
                        .padding(.top, 14)
                }
            }
        case let .failed(message):
            FailureView(message: message) { model.start(engine: engine, command: "clean") }
        }
    }
}

// MARK: - Otimizar

struct OptimizeView: View {
    @Bindable var model: ScanModel
    @Environment(SCEngine.self) private var engine

    var body: some View {
        switch model.phase {
        case .idle:
            Hero(planet: .moon, ring: false,
                 title: "Seu Mac afinado, sem mistério",
                 message: "Atualiza caches do sistema, repara preferências quebradas e reorganiza índices. Tarefas seguras, que você vê antes de rodar.") {
                VStack(spacing: 10) {
                    Button("Otimizar") { engine.openInTerminal(["optimize"]) }
                        .buttonStyle(PillButtonStyle())
                        .keyboardShortcut(.defaultAction)
                    Button("Ver o que será feito") { model.start(engine: engine, command: "optimize") }
                        .buttonStyle(PillButtonStyle(prominent: false))
                }
            }
        case .scanning:
            ScanningView(planet: .moon, ring: false, model: model, showBytes: false)
        case .done:
            ResultsLayout(model: model, showBytes: false) {
                PlanetView(style: .moon, size: 170)
                Text("\(model.itemCount) tarefas")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Text("em \(model.filledSections.count) grupos")
                    .foregroundStyle(.white.opacity(0.65))
                VStack(spacing: 10) {
                    Button("Otimizar agora") { engine.openInTerminal(["optimize"]) }
                        .buttonStyle(PillButtonStyle())
                    Button("Voltar") { model.reset() }
                        .buttonStyle(PillButtonStyle(prominent: false))
                }
                .padding(.top, 10)
                Text("A otimização abre no Terminal, onde o Space-Clean pede a senha de administrador quando precisa.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
        case let .failed(message):
            FailureView(message: message) { model.start(engine: engine, command: "optimize") }
        }
    }
}

// MARK: - Shared pieces

/// Big planet, a title, a short text and the screen's main buttons.
struct Hero<Actions: View>: View {
    let planet: PlanetStyle
    let ring: Bool
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 10)
            PlanetView(style: planet, size: ring ? 400 : 300, ring: ring)
                .frame(height: 300)
            Text(title)
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 8)
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .padding(.top, 8)
            actions
                .padding(.top, 26)
            Spacer(minLength: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 30)
    }
}

/// Planet with a small moon in orbit while the preview runs.
private struct ScanningView: View {
    let planet: PlanetStyle
    let ring: Bool
    let model: ScanModel
    let showBytes: Bool

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 10)
            ZStack {
                PlanetView(style: planet, size: ring ? 380 : 280, ring: ring)
                OrbitingMoon(radius: ring ? 175 : 150)
            }
            .frame(width: 380, height: 300)
            Text(showBytes && model.totalBytes > 0 ? ByteFormat.string(model.totalBytes) : "Analisando...")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
                .animation(.default, value: model.totalBytes)
                .padding(.top, 6)
            Text(model.current.map { "Verificando \($0)" } ?? "Preparando...")
                .foregroundStyle(.white.opacity(0.6))
                .padding(.top, 6)
            Button("Parar") { model.cancel() }
                .buttonStyle(PillButtonStyle(prominent: false))
                .padding(.top, 24)
            Spacer(minLength: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct OrbitingMoon: View {
    let radius: CGFloat

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let angle = t * 1.6
            Circle()
                .fill(RadialGradient(colors: [.white, Color(hex: 0x9FB4C8)], center: .topLeading, startRadius: 0, endRadius: 16))
                .frame(width: 14, height: 14)
                .shadow(color: .white.opacity(0.6), radius: 6)
                .offset(x: cos(angle) * radius, y: sin(angle) * radius * 0.32)
                .rotationEffect(.degrees(-16))
        }
        .allowsHitTesting(false)
    }
}

/// Summary column on the left, the preview's groups on the right.
private struct ResultsLayout<Summary: View>: View {
    let model: ScanModel
    let showBytes: Bool
    @ViewBuilder var summary: Summary

    var body: some View {
        HStack(alignment: .top, spacing: 26) {
            VStack(spacing: 6) {
                summary
                Spacer(minLength: 0)
            }
            .frame(width: 300)
            .padding(.top, 10)

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(model.filledSections) { section in
                        SectionCard(section: section, showBytes: showBytes)
                    }
                }
                .padding(.vertical, 10)
                .padding(.trailing, 6)
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
    }
}

private struct SectionCard: View {
    let section: ScanSection
    let showBytes: Bool
    @State private var expanded = true

    var body: some View {
        GlassCard(padding: 0) {
            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .foregroundStyle(.white.opacity(0.5))
                        Text(section.name).font(.system(size: 14, weight: .semibold))
                        Text("\(section.items.count)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                        Spacer()
                        if showBytes, section.bytes > 0 {
                            Text(ByteFormat.string(section.bytes))
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if expanded {
                    Divider().overlay(.white.opacity(0.06))
                    ForEach(section.items) { item in
                        HStack(spacing: 10) {
                            Image(systemName: item.kind == .action ? "circle.fill" : "exclamationmark.circle.fill")
                                .font(.system(size: item.kind == .action ? 5 : 12))
                                .foregroundStyle(item.kind == .action ? .white.opacity(0.4) : Color(hex: 0xF5C26B))
                                .frame(width: 14)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.label).font(.system(size: 13))
                                if !item.detail.isEmpty {
                                    Text(item.detail)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.white.opacity(0.5))
                                }
                            }
                            Spacer()
                            if showBytes, let bytes = item.bytes {
                                Text(ByteFormat.string(bytes))
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                    }
                    .padding(.bottom, 6)
                }
            }
        }
    }
}

/// Shown when the preview skipped the system caches for lack of sudo.
private struct AdminPreviewCard: View {
    @Environment(SCEngine.self) private var engine
    @Environment(Permissions.self) private var permissions

    var body: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Caches do sistema ficaram de fora", systemImage: "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xF5C26B))
                Text("Eles só podem ser lidos com a senha de administrador. A prévia completa abre no Terminal, pede a senha uma vez e não apaga nada.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Prévia completa") {
                        engine.openInTerminal(["clean", "--dry-run"], authenticateFirst: true)
                    }
                    .buttonStyle(ChipButtonStyle(active: true))
                    if !permissions.touchIDForSudo {
                        Button("Usar Touch ID") { engine.openInTerminal(["touchid"]) }
                            .buttonStyle(ChipButtonStyle())
                            .help("Troca a senha do sudo pela digital, neste Mac")
                    }
                }
            }
        }
    }
}

struct FailureView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 36))
                .foregroundStyle(Color(hex: 0xF5C26B))
            Text("Não foi possível concluir").font(.system(size: 20, weight: .bold))
            Text(message).foregroundStyle(.white.opacity(0.65))
            Button("Tentar de novo", action: retry)
                .buttonStyle(PillButtonStyle(prominent: false))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
