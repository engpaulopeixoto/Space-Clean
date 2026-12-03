import SwiftUI

/// What each `sc optimize` task is called and does, in Portuguese. Keys are
/// the English names the CLI prints after ➤ (lib/optimize/catalog.sh).
enum OptimizeCatalog {
    static let tasks: [String: (title: String, detail: String)] = [
        "Finder Cache Refresh": ("Caches do Finder", "Refaz as miniaturas do Quick Look e o cache de ícones."),
        "App State Cleanup": ("Estado dos apps", "Remove estados de janelas salvos há mais de 30 dias."),
        "Broken Config Repair": ("Preferências quebradas", "Encontra e repara arquivos de preferências corrompidos."),
        "Network Cache Refresh": ("Cache de DNS", "Renova o cache de nomes de sites."),
        "Database Optimization": ("Bancos de dados", "Compacta os bancos do Mail, Safari e Mensagens. Pula os apps abertos."),
        "Prevent Finder .DS_Store": ("Sem .DS_Store em rede e USB", "Impede o Finder de criar .DS_Store em discos de rede e USB."),
        "Legacy Overrides": ("Ajustes antigos", "Remove ajustes ocultos de App Nap e verificação de imagens deixados por apps antigos."),
        "Network Stack Refresh": ("Rede", "Renova a tabela de rotas e o cache ARP."),
        "Permission Repair": ("Permissões", "Corrige permissões das pastas da sua conta."),
        "Spotlight Optimization": ("Spotlight", "Refaz o índice se a busca estiver lenta."),
        "Spotlight Orphan Rules": ("Regras do Spotlight", "Remove regras de busca de apps que já foram removidos."),
        "Periodic Maintenance": ("Manutenção periódica", "Roda as rotinas diárias, semanais e mensais do macOS, se atrasadas."),
        "Shared File Lists": ("Favoritos e recentes", "Repara os favoritos do Finder e a lista de documentos recentes."),
        "Disk Health": ("Saúde do disco", "Verifica a integridade do sistema de arquivos."),
        "Login Items": ("Itens de início", "Procura itens de início de sessão quebrados."),
        "Login Items Audit": ("Itens de início", "Procura itens de início de sessão quebrados."),
        "Quarantine Database Cleanup": ("Histórico de downloads", "Limpa o histórico de downloads que o Gatekeeper guarda."),
        "Launch Agents Cleanup": ("Agentes de inicialização", "Aponta agentes cujos programas não existem mais."),
        "Notifications": ("Notificações", "Remove notificações antigas já entregues."),
        "Usage Data": ("Dados de uso", "Limpa dados antigos de rastreamento de uso."),
    ]

    static func title(_ name: String) -> String { tasks[name]?.title ?? name }
    static func detail(_ name: String) -> String { tasks[name]?.detail ?? "" }
}

struct OptimizeLine: Identifiable, Hashable {
    enum Kind { case done, preview, attention, review, error, info }
    let id = UUID()
    let kind: Kind
    let text: String

    static func kind(for marker: Character) -> Kind? {
        switch marker {
        case "✓": .done
        case "○": .preview
        case "◎": .attention
        case "⊙": .review
        case "☻", "✗": .error
        case "•", "↳": .info
        default: nil
        }
    }
}

struct OptimizeTask: Identifiable {
    enum State { case pending, running, finished }
    let id = UUID()
    let name: String
    var state: State = .pending
    var preview: [OptimizeLine] = []
    var result: [OptimizeLine] = []

    enum Outcome { case done, attention, failed, nothing }
    var outcome: Outcome {
        if result.contains(where: { $0.kind == .error }) { return .failed }
        if result.contains(where: { $0.kind == .attention || $0.kind == .review }) { return .attention }
        if result.contains(where: { $0.kind == .done }) { return .done }
        return .nothing
    }
}

/// `sc optimize`: the preview fills the task list, the real run updates each
/// task as the CLI reaches it.
@MainActor
@Observable
final class OptimizeModel {
    enum Phase: Equatable { case idle, previewing, ready, running, finished, failed(String) }

    private(set) var phase: Phase = .idle
    private(set) var tasks: [OptimizeTask] = []
    /// The "⚙ Sistema ..." line and the diagnosis lines before the tasks.
    private(set) var system: String?
    private(set) var diagnosis: [OptimizeLine] = []
    private(set) var summary: [String] = []
    private var currentIndex: Int?
    private var inSummary = false
    private var runningReal = false
    private var task: Task<Void, Never>?

    var running: OptimizeTask? { tasks.first { $0.state == .running } }
    var finishedCount: Int { tasks.filter { $0.state == .finished }.count }
    func count(_ outcome: OptimizeTask.Outcome) -> Int { tasks.filter { $0.outcome == outcome }.count }

    func preview(engine: SCEngine) {
        tasks = []
        system = nil
        diagnosis = []
        runningReal = false
        stream(engine: engine, arguments: ["optimize", "--dry-run"], next: .ready, during: .previewing)
    }

    func run(engine: SCEngine) {
        for index in tasks.indices {
            tasks[index].state = .pending
            tasks[index].result = []
        }
        diagnosis = []
        runningReal = true
        stream(engine: engine, arguments: ["optimize"], next: .finished, during: .running)
    }

    func reset() {
        task?.cancel()
        task = nil
        phase = .idle
        tasks = []
    }

    private func stream(engine: SCEngine, arguments: [String], next: Phase, during: Phase) {
        task?.cancel()
        summary = []
        currentIndex = nil
        inSummary = false
        phase = during
        task = Task {
            do {
                for try await line in engine.stream(arguments) { consume(line) }
                finishCurrent()
                phase = next
            } catch {
                finishCurrent()
                if !Task.isCancelled {
                    phase = runningReal && !tasks.isEmpty ? .finished : .failed(error.localizedDescription)
                }
            }
        }
    }

    private func finishCurrent() {
        if let index = currentIndex, runningReal { tasks[index].state = .finished }
    }

    private func consume(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard let marker = line.first else { return }
        let body = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)

        if line.contains("otimizações aplicadas") || line.contains("Optimization Complete")
            || line.contains("Dry Run Complete") || line.contains("Prévia concluída") {
            finishCurrent()
            currentIndex = nil
            inSummary = true
        }
        if inSummary {
            summary.append(line)
            return
        }
        if marker == "➤" {
            finishCurrent()
            if let index = tasks.firstIndex(where: { $0.name == body }) {
                currentIndex = index
            } else {
                tasks.append(OptimizeTask(name: body))
                currentIndex = tasks.count - 1
            }
            if runningReal, let index = currentIndex { tasks[index].state = .running }
            return
        }
        if marker == "⚙" {
            system = body
            return
        }
        guard let kind = OptimizeLine.kind(for: marker) else { return }
        let item = OptimizeLine(kind: kind, text: body)
        if let index = currentIndex {
            if runningReal { tasks[index].result.append(item) } else { tasks[index].preview.append(item) }
        } else {
            diagnosis.append(item)
        }
    }
}

// MARK: - Screen

struct OptimizeView: View {
    let model: OptimizeModel
    @Environment(SCEngine.self) private var engine
    @State private var expanded: Set<String> = []

    var body: some View {
        switch model.phase {
        case .idle where ProcessInfo.processInfo.environment["SPACECLEAN_AUTOSCAN"] == "1":
            // Development aid: start the preview at once (for screenshots).
            Color.clear.onAppear { model.preview(engine: engine) }
        case .idle:
            Hero(planet: .moon, ring: false,
                 title: "Seu Mac afinado, sem mistério",
                 message: "Atualiza caches do sistema, repara preferências quebradas e reorganiza índices. Você vê cada tarefa antes de rodar.") {
                Button("Ver as tarefas") { model.preview(engine: engine) }
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        case .previewing:
            VStack(spacing: 14) {
                PlanetView(style: .moon, size: 220).frame(height: 220)
                Text("Verificando o que pode ser feito...")
                    .font(.system(size: 18, weight: .semibold))
                Text("\(model.tasks.count) tarefas encontradas")
                    .foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready, .running, .finished:
            checklist
        case let .failed(message):
            FailureView(message: message) { model.preview(engine: engine) }
        }
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 8) {
                    if model.phase == .ready, !model.diagnosis.isEmpty || model.system != nil {
                        diagnosisCard
                    }
                    ForEach(model.tasks) { task in
                        row(task)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.never)
            footer
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 24, weight: .bold))
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            if model.phase != .running {
                Button { model.reset() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Fechar")
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 14)
    }

    private var title: String {
        switch model.phase {
        case .running: "Otimizando"
        case .finished: "Otimização concluída"
        default: "Pronto para otimizar"
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .running:
            return "\(model.finishedCount) de \(model.tasks.count) tarefas" + (model.running.map { " · \(OptimizeCatalog.title($0.name))" } ?? "")
        case .finished:
            var parts = ["\(model.count(.done)) feitas"]
            if model.count(.nothing) > 0 { parts.append("\(model.count(.nothing)) sem nada a fazer") }
            if model.count(.attention) > 0 { parts.append("\(model.count(.attention)) com aviso") }
            if model.count(.failed) > 0 { parts.append("\(model.count(.failed)) com falha") }
            return parts.joined(separator: " · ")
        default:
            return "\(model.tasks.count) tarefas de manutenção. Nenhum arquivo seu é apagado."
        }
    }

    private var diagnosisCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let system = model.system {
                Label(system, systemImage: "gearshape").font(.system(size: 12, weight: .semibold))
            }
            ForEach(model.diagnosis) { line in
                lineView(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ task: OptimizeTask) -> some View {
        let lines = model.phase == .ready ? task.preview : task.result
        let isOpen = expanded.contains(task.name)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                stateIcon(task).frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(OptimizeCatalog.title(task.name)).font(.system(size: 13.5, weight: .semibold))
                    Text(OptimizeCatalog.detail(task.name))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                if let badge = badge(task) {
                    Text(badge.0)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(badge.1)
                }
                if !lines.isEmpty {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isOpen { expanded.remove(task.name) } else { expanded.insert(task.name) }
                }
            }
            if isOpen, !lines.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(lines) { lineView($0) }
                }
                .padding(.leading, 50)
                .padding(.trailing, 16)
                .padding(.bottom, 12)
            }
        }
        .background(.white.opacity(task.state == .running ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 12))
        .opacity(model.phase == .running && task.state == .pending ? 0.55 : 1)
    }

    @ViewBuilder private func stateIcon(_ task: OptimizeTask) -> some View {
        switch (model.phase, task.state) {
        case (.running, .running):
            ProgressView().controlSize(.small)
        case (.running, .pending):
            Image(systemName: "circle.dotted").foregroundStyle(.white.opacity(0.4))
        case (_, .finished):
            switch task.outcome {
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: 0x5FD38D))
            case .attention: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color(hex: 0xF5C26B))
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Color(hex: 0xFF7A7A))
            case .nothing: Image(systemName: "minus.circle").foregroundStyle(.white.opacity(0.45))
            }
        default:
            Image(systemName: task.preview.contains { $0.kind == .attention } ? "exclamationmark.circle" : "wrench.and.screwdriver")
                .foregroundStyle(task.preview.contains { $0.kind == .attention } ? Color(hex: 0xF5C26B) : Color(hex: 0xB9C2E0))
        }
    }

    private func badge(_ task: OptimizeTask) -> (String, Color)? {
        guard task.state == .finished else {
            if model.phase == .ready, task.preview.contains(where: { $0.kind == .attention }) {
                return ("ver aviso", Color(hex: 0xF5C26B))
            }
            return nil
        }
        switch task.outcome {
        case .done: return ("feita", Color(hex: 0x5FD38D))
        case .attention: return ("aviso", Color(hex: 0xF5C26B))
        case .failed: return ("falhou", Color(hex: 0xFF7A7A))
        case .nothing: return ("nada a fazer", .white.opacity(0.45))
        }
    }

    private func lineView(_ line: OptimizeLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol(line.kind))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color(line.kind))
            Text(line.text)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func symbol(_ kind: OptimizeLine.Kind) -> String {
        switch kind {
        case .done: "checkmark"
        case .preview: "circle"
        case .attention: "exclamationmark.triangle.fill"
        case .review: "eye"
        case .error: "xmark"
        case .info: "arrow.turn.down.right"
        }
    }

    private func color(_ kind: OptimizeLine.Kind) -> Color {
        switch kind {
        case .done: Color(hex: 0x5FD38D)
        case .attention, .review: Color(hex: 0xF5C26B)
        case .error: Color(hex: 0xFF7A7A)
        default: .white.opacity(0.5)
        }
    }

    private var footer: some View {
        HStack {
            Text(footerNote)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.5))
            Spacer()
            switch model.phase {
            case .ready:
                Button("Otimizar agora") { model.run(engine: engine) }
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
            case .finished:
                Button("Concluir") { model.reset() }
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
            default:
                EmptyView()
            }
        }
        .padding(.top, 14)
    }

    private var footerNote: String {
        switch model.phase {
        case .ready: "Clique numa tarefa para ver o que a prévia encontrou. Se alguma precisar de administrador, o macOS pede a senha."
        case .running: "Pode levar alguns minutos. Não feche o app."
        default: "Clique numa tarefa para ver o resultado."
        }
    }
}
