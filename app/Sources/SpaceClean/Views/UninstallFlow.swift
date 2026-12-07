import AppKit
import SwiftUI

/// One row of the plan the CLI printed before asking.
struct PlanRow: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A heading or a line about an app.
        case heading
        /// A file that goes with the app; the CLI decides, not a choice.
        case automatic
        /// Personal data the person may keep or remove (absolute path).
        case personal(path: String)
        /// Anything else the CLI printed (warnings, system files).
        case note
    }

    let id: Int
    let text: String
    let kind: Kind
}

/// One `sc uninstall` run inside the app. The CLI scans, prints its plan and
/// waits at "Enter confirma, ESC cancela"; the app shows that plan and sends
/// Enter only when the person clicks Desinstalar (ESC on Cancelar). To change
/// which personal data goes, the app cancels that run and starts the CLI
/// again with `--select-data`, so the plan on screen is always the CLI's own.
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
    private(set) var plan: [PlanRow] = []
    /// The CLI's own summary line ("Remover 1 app, 13.1MB...").
    private(set) var question = ""
    private(set) var result: [String] = []
    private(set) var names: [String] = []
    /// Whether this run removes the apps' data too (`--with-data`).
    private(set) var withData = true
    /// Personal data the CLI selected in the plan on screen.
    private(set) var planSelection = Set<String>()
    /// Personal data the person wants removed; differs from `planSelection`
    /// until the CLI is asked again.
    var dataChoice = Set<String>()
    /// What the removed apps still left behind, from the check after removal.
    private(set) var residues: [Residue] = []
    private(set) var checkingResidue = false
    private(set) var residueNote = ""
    var residueSelection = Set<String>()
    private var targets: [InstalledApp] = []
    private var session: PTYSession?
    private var transcript = ""
    private var confirmedAt: String.Index?
    /// The current session was cancelled to start again with a new selection.
    private var restarting = false
    private var selectionFile: URL?
    private var engine: SCEngine?

    var isActive: Bool { phase != .idle }
    var selectionChanged: Bool { phase == .confirm && dataChoice != planSelection }
    var personalPaths: [String] {
        plan.compactMap { if case let .personal(path) = $0.kind { path } else { nil } }
    }

    func start(engine: SCEngine, apps: [InstalledApp], withData: Bool) {
        self.engine = engine
        targets = apps
        names = apps.map(\.name)
        self.withData = withData
        // Its own residue check follows; the folder watcher stays out of it.
        AppWatcher.shared.ignore(bundleIDs: apps.map(\.bundleID))
        residues = []
        residueSelection = []
        residueNote = ""
        checkingResidue = false
        launch(extra: withData ? ["--with-data"] : [])
    }

    private func launch(extra: [String]) {
        guard let engine else { return }
        transcript = ""
        plan = []
        planSelection = []
        dataChoice = []
        result = []
        question = ""
        status = "Procurando os arquivos dos apps..."
        confirmedAt = nil
        restarting = false
        phase = .preparing
        do {
            let session = try engine.startOnTerminal(["uninstall"] + extra + targets.map(\.uninstallName))
            session.onOutput = { [weak self] text in self?.consume(text) }
            session.onExit = { [weak self] code in self?.finish(code) }
            self.session = session
        } catch {
            result = [error.localizedDescription]
            phase = .finished(ok: false)
        }
    }

    /// Cancels the plan on screen and asks the CLI for a new one with
    /// exactly the chosen personal data selected.
    func applyDataChoice() {
        guard selectionChanged else { return }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("space-clean-selection-\(UUID().uuidString).txt")
        let text = dataChoice.sorted().joined(separator: "\n") + "\n"
        do {
            try text.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            NSSound.beep()
            return
        }
        cleanupSelectionFile()
        selectionFile = file
        restarting = true
        status = "Atualizando o plano..."
        phase = .preparing
        session?.send("\u{1b}")
    }

    func confirm() {
        guard phase == .confirm, !selectionChanged else { return }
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
            restarting = false
            session?.terminate()
        default:
            break
        }
    }

    func close() {
        restarting = false
        session?.terminate()
        session = nil
        cleanupSelectionFile()
        phase = .idle
    }

    private func cleanupSelectionFile() {
        if let selectionFile { try? FileManager.default.removeItem(at: selectionFile) }
        selectionFile = nil
    }

    private func consume(_ text: String) {
        transcript += text
        guard !restarting else { return }
        let lines = Self.lines(transcript)
        if let last = lines.last { status = Self.spinnerless(last) }

        guard phase == .preparing, Self.isPrompt(transcript) else { return }
        // The plan is what the CLI printed from its "files to be removed"
        // heading (or the matched list) down to the prompt line.
        let start = lines.lastIndex { $0.hasPrefix("Arquivos a remover") || $0.hasPrefix("Files to be removed") }
            ?? lines.lastIndex { $0.contains("app(s)") || $0.hasPrefix("Encontrado") }
            ?? 0
        let body = lines[start...].filter { !Self.isPrompt($0) && !Self.isSpinner($0) }
        plan = Self.parsePlan(Array(body))
        planSelection = Set(plan.compactMap { row in
            if case let .personal(path) = row.kind, row.text.hasPrefix("✓") { return path }
            return nil
        })
        dataChoice = planSelection
        if let promptLine = lines.last(where: Self.isPrompt) {
            question = promptLine
                .replacingOccurrences(of: "➤", with: "")
                .components(separatedBy: "  Enter").first?
                .trimmingCharacters(in: .whitespaces) ?? ""
        }
        phase = .confirm
    }

    /// Splits the plan into rows. Lines under the "Dados pessoais" headings
    /// are personal data; their path is the text before " · " with ~ expanded.
    nonisolated static func parsePlan(_ lines: [String], home: String = NSHomeDirectory()) -> [PlanRow] {
        var rows: [PlanRow] = []
        var inPersonal = false
        for (index, raw) in lines.enumerated() {
            let line = raw.replacingOccurrences(of: ", press D to choose", with: "")
                .replacingOccurrences(of: ", pressione D para escolher", with: "")
            let lower = line.lowercased()
            if lower.hasPrefix("dados pessoais") || lower.hasPrefix("personal data") {
                inPersonal = true
                rows.append(PlanRow(id: index, text: line, kind: .heading))
                continue
            }
            let marker = line.first
            if inPersonal, marker == "✓" || marker == "⊙" {
                let body = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                let shown = body.components(separatedBy: " · ").first ?? body
                let path = shown == "~" ? home : shown.hasPrefix("~/") ? home + shown.dropFirst(1) : shown
                rows.append(PlanRow(id: index, text: line, kind: path.hasPrefix("/") ? .personal(path: path) : .note))
                continue
            }
            if marker == "✓" {
                rows.append(PlanRow(id: index, text: line, kind: .automatic))
            } else if marker == "◎" || marker == "⊙" || marker == "⚠" {
                rows.append(PlanRow(id: index, text: line, kind: .note))
            } else {
                rows.append(PlanRow(id: index, text: line, kind: .heading))
            }
        }
        return rows
    }

    private func finish(_ code: Int32) {
        session = nil
        if restarting {
            launch(extra: selectionFile.map { ["--select-data=\($0.path)"] } ?? [])
            return
        }
        cleanupSelectionFile()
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
                let teams = InstalledApps.teams()
                let logins = LoginItems.list()
                return apps.flatMap { app -> [Residue] in
                    ResidueScanner.appStillPresent(bundleID: app.bundleID)
                        ? [] : ResidueScanner.scan(bundleID: app.bundleID, name: app.name, appPath: app.path,
                                                   teams: teams, loginItems: logins)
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
            residueNote = ResidueText.outcome(moved: outcome.moved.count, failed: outcome.failed.map(\.1))
            checkResidue()
        }
    }

    nonisolated static func lines(_ text: String) -> [String] {
        text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    nonisolated static func isPrompt(_ text: String) -> Bool {
        text.contains("ESC cancela") || text.contains("ESC cancel")
    }

    nonisolated static func isSpinner(_ line: String) -> Bool {
        guard let first = line.unicodeScalars.first else { return false }
        return (0x2800...0x28FF).contains(first.value)
    }

    nonisolated static func spinnerless(_ line: String) -> String {
        isSpinner(line) ? String(line.dropFirst()).trimmingCharacters(in: .whitespaces) : line
    }
}

/// Sheet over the Apps screen while an uninstall runs.
struct UninstallSheet: View {
    @Bindable var run: UninstallRunModel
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
                    ? "Remoção completa: o app e os dados dele vão para a Lixeira. Os dados pessoais marcados saem junto; desmarque o que quiser manter. Os que começam desmarcados podem ser de outro app ou guardar coisas suas (perfis de navegador, jogos, máquinas virtuais, dados compartilhados). Depois da remoção o Space Clean confere o que restou."
                    : "O app vai para a Lixeira com os arquivos que acompanham ele. Marque os dados pessoais que também devem sair.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if !run.personalPaths.isEmpty {
                        Button("Marcar todos") { run.dataChoice = Set(run.personalPaths) }
                            .buttonStyle(.link)
                        Button("Desmarcar todos") { run.dataChoice = [] }
                            .buttonStyle(.link)
                    }
                    Spacer()
                    Button("Cancelar") { run.cancel() }
                        .keyboardShortcut(.cancelAction)
                    if run.selectionChanged {
                        Button("Atualizar o plano") { run.applyDataChoice() }
                            .keyboardShortcut(.defaultAction)
                            .help("O Space Clean refaz o plano com a sua escolha antes de remover.")
                    } else {
                        Button("Desinstalar") { run.confirm() }
                            .keyboardShortcut(.defaultAction)
                            .tint(.red)
                    }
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
                if ok {
                    ResidueListView(
                        residues: run.residues,
                        selection: $run.residueSelection,
                        checking: run.checkingResidue,
                        note: run.residueNote,
                        onTrash: run.trashSelectedResidue
                    )
                }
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
        .frame(width: 620)
    }

    private var header: some View {
        HStack(spacing: 12) {
            LogoView(size: 36, shadow: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(run.names.count == 1 ? "Desinstalar \(run.names[0])" : "Desinstalar \(run.names.count) apps")
                    .font(.headline)
                Text(run.phase == .confirm && !run.question.isEmpty && !run.selectionChanged
                    ? run.question : "Revise antes de confirmar.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var planList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(run.plan) { row in planRow(row) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(maxHeight: 320)
        .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private func planRow(_ row: PlanRow) -> some View {
        switch row.kind {
        case let .personal(path):
            Toggle(isOn: Binding(
                get: { run.dataChoice.contains(path) },
                set: { on in
                    if on { run.dataChoice.insert(path) } else { run.dataChoice.remove(path) }
                }
            )) {
                Text(String(row.text.dropFirst()).trimmingCharacters(in: .whitespaces))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(run.dataChoice.contains(path) ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .toggleStyle(.checkbox)
            .padding(.leading, 14)
        case .automatic, .note:
            Text(row.text)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(row.kind == .note ? .secondary : .primary)
                .padding(.leading, 14)
                .textSelection(.enabled)
        case .heading:
            Text(row.text)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.top, 4)
                .textSelection(.enabled)
        }
    }
}

enum PathText {
    /// The home folder shown as ~, only at a path boundary.
    static func tilde(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
