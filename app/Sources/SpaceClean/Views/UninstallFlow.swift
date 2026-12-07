import AppKit
import SwiftUI

/// One `sc uninstall` run inside the app. The CLI scans, prints its plan and
/// waits at "Enter confirma, ESC cancela"; the app shows that plan and sends
/// Enter only when the person clicks Desinstalar (ESC on Cancelar).
@MainActor
@Observable
final class UninstallRunModel {
    enum Phase: Equatable {
        case idle
        case preparing
        case confirm
        case removing
        case finished(ok: Bool)
    }

    private(set) var phase: Phase = .idle
    private(set) var status = ""
    /// The CLI's plan, as it printed it before asking.
    private(set) var plan: [String] = []
    /// The CLI's own summary line ("Remover 1 app, 13.1MB...").
    private(set) var question = ""
    private(set) var result: [String] = []
    private(set) var names: [String] = []
    /// Whether this run removes the apps' data too (`--with-data`).
    private(set) var withData = true
    /// What the removed apps still left behind, from the check after removal.
    private(set) var residues: [Residue] = []
    private(set) var checkingResidue = false
    private(set) var residueNote = ""
    var residueSelection = Set<String>()
    private var targets: [InstalledApp] = []
    private var session: PTYSession?
    private var transcript = ""
    private var confirmedAt: String.Index?

    var isActive: Bool { phase != .idle }

    func start(engine: SCEngine, apps: [InstalledApp], withData: Bool) {
        targets = apps
        names = apps.map(\.name)
        self.withData = withData
        residues = []
        residueSelection = []
        residueNote = ""
        checkingResidue = false
        transcript = ""
        plan = []
        result = []
        question = ""
        status = "Procurando os arquivos dos apps..."
        confirmedAt = nil
        phase = .preparing
        do {
            let flags = withData ? ["--with-data"] : []
            let session = try engine.startOnTerminal(["uninstall"] + flags + apps.map(\.uninstallName))
            session.onOutput = { [weak self] text in self?.consume(text) }
            session.onExit = { [weak self] code in self?.finish(code) }
            self.session = session
        } catch {
            result = [error.localizedDescription]
            phase = .finished(ok: false)
        }
    }

    func confirm() {
        guard phase == .confirm else { return }
        confirmedAt = transcript.endIndex
        status = "Removendo..."
        phase = .removing
        session?.send("\r")
    }

    func cancel() {
        switch phase {
        case .confirm:
            session?.send("\u{1b}")
        case .preparing, .removing:
            session?.terminate()
        default:
            break
        }
    }

    func close() {
        session?.terminate()
        session = nil
        phase = .idle
    }

    private func consume(_ text: String) {
        transcript += text
        let lines = Self.lines(transcript)
        if let last = lines.last { status = Self.spinnerless(last) }

        guard phase == .preparing, Self.isPrompt(transcript) else { return }
        // The plan is what the CLI printed from its "files to remove" heading
        // (or the matched list) down to the prompt line.
        let start = lines.lastIndex { $0.hasPrefix("Arquivos a remover") || $0.hasPrefix("Files to remove") }
            ?? lines.lastIndex { $0.contains("app(s)") || $0.hasPrefix("Encontrado") }
            ?? 0
        let body = lines[start...].filter { !Self.isPrompt($0) && !Self.isSpinner($0) }
        plan = body.map { $0.replacingOccurrences(of: ", press D to choose", with: "")
            .replacingOccurrences(of: ", pressione D para escolher", with: "") }
        if let promptLine = lines.last(where: Self.isPrompt) {
            question = promptLine
                .replacingOccurrences(of: "➤", with: "")
                .components(separatedBy: "  Enter").first?
                .trimmingCharacters(in: .whitespaces) ?? ""
        }
        phase = .confirm
    }

    private func finish(_ code: Int32) {
        session = nil
        let tail = confirmedAt.map { String(transcript[$0...]) } ?? transcript
        result = Self.lines(tail).filter { !Self.isSpinner($0) && !Self.isPrompt($0) }.suffix(12).map { $0 }
        let ok = code == 0 && confirmedAt != nil
        phase = .finished(ok: ok)
        if ok { checkResidue() }
    }

    /// After a removal, look for anything the apps still left behind.
    func checkResidue() {
        let apps = targets
        checkingResidue = true
        Task {
            let found = await Task.detached { () -> [Residue] in
                apps.flatMap { app -> [Residue] in
                    ResidueScanner.appStillPresent(bundleID: app.bundleID)
                        ? [] : ResidueScanner.scan(bundleID: app.bundleID, name: app.name)
                }
            }.value
            residues = found
            residueSelection = Set(found.filter(\.preselected).map(\.id))
            checkingResidue = false
        }
    }

    /// Moves the selected residue to the Trash, then checks again.
    func trashSelectedResidue() {
        let chosen = residues.filter { residueSelection.contains($0.id) && $0.trashable }
        guard !chosen.isEmpty else { return }
        checkingResidue = true
        Task {
            let outcome = await Task.detached { ResidueScanner.trash(chosen) }.value
            residueNote = outcome.failed.isEmpty
                ? "\(outcome.moved.count) \(outcome.moved.count == 1 ? "item foi" : "itens foram") para a Lixeira."
                : "\(outcome.moved.count) para a Lixeira, \(outcome.failed.count) não: \(outcome.failed[0].1)"
            checkResidue()
        }
    }

    static func lines(_ text: String) -> [String] {
        text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func isPrompt(_ text: String) -> Bool {
        text.contains("ESC cancela") || text.contains("ESC cancel")
    }

    static func isSpinner(_ line: String) -> Bool {
        guard let first = line.unicodeScalars.first else { return false }
        return (0x2800...0x28FF).contains(first.value)
    }

    static func spinnerless(_ line: String) -> String {
        isSpinner(line) ? String(line.dropFirst()).trimmingCharacters(in: .whitespaces) : line
    }
}

/// Sheet over the Apps screen while an uninstall runs.
struct UninstallSheet: View {
    let run: UninstallRunModel
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            switch run.phase {
            case .preparing, .removing:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(run.status).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                HStack {
                    Spacer()
                    if run.phase == .preparing {
                        Button("Cancelar") { run.cancel() }
                    }
                }
            case .confirm:
                planList
                Text(run.withData
                    ? "Remoção completa: o app e os dados dele vão para a Lixeira (✓). Ficam só os itens com ⊙, que podem ser de outro app ou guardar coisas suas (perfis de navegador, jogos, máquinas virtuais, dados compartilhados); depois da remoção o Space Clean confere o que restou."
                    : "O app vai para a Lixeira com os arquivos marcados com ✓. Os marcados com ⊙ (dados do app) ficam.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancelar") { run.cancel() }
                        .keyboardShortcut(.cancelAction)
                    Button("Desinstalar") { run.confirm() }
                        .keyboardShortcut(.defaultAction)
                        .tint(.red)
                }
            case let .finished(ok):
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(run.result.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                if ok { residueSection }
                HStack {
                    Image(systemName: ok ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(ok ? .green : .secondary)
                    Text(ok ? "Desinstalação concluída." : "Nada foi removido.")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button("Concluir") {
                        run.close()
                        onDone()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            case .idle:
                EmptyView()
            }
        }
        .padding(22)
        .frame(width: 600)
    }

    private var header: some View {
        HStack(spacing: 12) {
            LogoView(size: 36, shadow: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(run.names.count == 1 ? "Desinstalar \(run.names[0])" : "Desinstalar \(run.names.count) apps")
                    .font(.headline)
                Text(run.phase == .confirm && !run.question.isEmpty ? run.question : "Revise antes de confirmar.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// What the check after removal found, with a way to finish the job.
    @ViewBuilder private var residueSection: some View {
        if run.checkingResidue {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Procurando resíduos...").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        } else if run.residues.isEmpty {
            Label(run.residueNote.isEmpty ? "Nenhum resíduo encontrado." : "\(run.residueNote) Nenhum resíduo restante.",
                  systemImage: "sparkles")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.green)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(run.residues.count == 1 ? "Ainda resta 1 item" : "Ainda restam \(run.residues.count) itens")
                    .font(.system(size: 12.5, weight: .semibold))
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(run.residues) { item in residueRow(item) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .frame(maxHeight: 180)
                .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                if !run.residueNote.isEmpty {
                    Text(run.residueNote).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Os itens vão para a Lixeira; dá para recuperar de lá.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Mover selecionados para a Lixeira") { run.trashSelectedResidue() }
                        .disabled(!run.residues.contains { run.residueSelection.contains($0.id) && $0.trashable })
                }
            }
        }
    }

    private func residueRow(_ item: Residue) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(
                get: { run.residueSelection.contains(item.id) },
                set: { on in
                    if on { run.residueSelection.insert(item.id) } else { run.residueSelection.remove(item.id) }
                }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!item.trashable)
            VStack(alignment: .leading, spacing: 1) {
                Text(PathText.tilde(item.path))
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.note).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Mostrar no Finder")
        }
    }

    private var planList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(run.plan.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 11.5, weight: line.hasPrefix("✓") || line.hasPrefix("⊙") ? .regular : .semibold,
                                      design: line.hasPrefix("✓") || line.hasPrefix("⊙") ? .monospaced : .default))
                        .foregroundStyle(line.hasPrefix("⊙") ? .secondary : .primary)
                        .padding(.leading, line.hasPrefix("✓") || line.hasPrefix("⊙") ? 14 : 0)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(maxHeight: 300)
        .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
    }
}

enum PathText {
    /// The home folder shown as ~, only at a path boundary.
    static func tilde(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
