import AppKit
import SwiftUI

/// Analisar: the disk map plus the finders that point at what takes space.
struct AnalyzeScreen: View {
    enum Tab: String, CaseIterable, Hashable {
        case disk = "Disco"
        case duplicates = "Duplicados"
        case large = "Grandes e antigos"
        case projects = "Projetos"
        case installers = "Instaladores"
    }

    @Bindable var model: AnalyzeModel
    let extras: AnalyzeExtras
    @AppStorage("analyzeTab") private var tab: Tab = .disk
    private var finder: FinderModel { extras.finder }
    private var projects: PreviewModel { extras.projects }
    private var installers: PreviewModel { extras.installers }

    var body: some View {
        VStack(spacing: 10) {
            GlassSegmented(items: Tab.allCases, selection: $tab) { Text($0.rawValue) }
                .padding(.top, 4)
            switch tab {
            case .disk: AnalyzeView(model: model)
            case .duplicates: DuplicatesView(model: finder)
            case .large: LargeFilesView(model: finder)
            case .projects:
                PreviewView(model: projects, title: "Artefatos de projetos",
                            detail: "node_modules, target, build, .venv e outras pastas que as ferramentas recriam sozinhas. Projetos em uso, com arquivos do Git ou mexidos há menos de 7 dias ficam de fora.",
                            action: "Escolher e limpar no Terminal")
            case .installers:
                PreviewView(model: installers, title: "Instaladores esquecidos",
                            detail: ".dmg, .pkg e .zip de instalação em Downloads, na Mesa e em outras pastas comuns.",
                            action: "Escolher e apagar no Terminal")
            }
        }
    }
}

/// State of the finders, kept by ContentView so a search survives leaving
/// the screen.
final class AnalyzeExtras {
    let finder = FinderModel()
    let projects = PreviewModel(command: "purge")
    let installers = PreviewModel(command: "installer")
}

// MARK: - Duplicates and large files

@Observable
final class FinderModel {
    var root = NSHomeDirectory()
    private(set) var result: FileFinder.Result?
    private(set) var scanning = false
    /// Duplicates and large files are picked apart.
    var selection = Set<String>()
    var largeSelection = Set<String>()
    var note = ""
    private var task: Task<Void, Never>?

    func scan() {
        task?.cancel()
        scanning = true
        note = ""
        selection = []
        largeSelection = []
        let root = root
        task = Task { @MainActor in
            let found = await Task.detached(priority: .utility) {
                FileFinder.scan(root: root, isCancelled: { Task.isCancelled })
            }.value
            guard !Task.isCancelled else { return }
            result = found
            // Every copy but the oldest of each group starts selected.
            selection = Set(found.duplicates.flatMap { $0.files.dropFirst().map(\.path) })
            scanning = false
        }
    }

    func cancel() {
        task?.cancel()
        scanning = false
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: root)
        panel.prompt = "Procurar aqui"
        if panel.runModal() == .OK, let url = panel.url {
            root = url.path
            scan()
        }
    }

    func trash(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        scanning = true
        Task { @MainActor in
            let outcome = await Task.detached { FileFinder.trash(paths) }.value
            let gone = Set(outcome.moved)
            if var current = result {
                current.large.removeAll { gone.contains($0.path) }
                current.duplicates = current.duplicates.compactMap { group in
                    let left = group.files.filter { !gone.contains($0.path) }
                    return left.count > 1 ? DuplicateGroup(files: left) : nil
                }
                result = current
            }
            selection.subtract(gone)
            largeSelection.subtract(gone)
            note = ResidueText.outcome(moved: outcome.moved.count, failed: outcome.failed.map(\.1))
            scanning = false
        }
    }

    static func selectedSize(_ chosen: Set<String>, in files: [FoundFile]) -> Int64 {
        files.filter { chosen.contains($0.path) }.reduce(0) { $0 + $1.size }
    }
}

private struct FinderToolbar: View {
    @Bindable var model: FinderModel
    let summary: String

    var body: some View {
        HStack(spacing: 10) {
            Button { model.chooseFolder() } label: {
                Label(PathText.tilde(model.root), systemImage: "folder")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .buttonStyle(ChipButtonStyle())
            .disabled(model.scanning)
            Text(summary).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            Spacer()
            if model.scanning {
                ProgressView().controlSize(.small)
                Button("Parar") { model.cancel() }.buttonStyle(ChipButtonStyle())
            } else {
                Button { model.scan() } label: {
                    Label(model.result == nil ? "Procurar" : "Procurar de novo", systemImage: "magnifyingglass")
                }
                .buttonStyle(ChipButtonStyle(active: true))
            }
        }
    }
}

private struct FileLine: View {
    let file: FoundFile
    let checked: Bool
    let toggle: () -> Void
    var badge: String?

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(checked ? .white : .white.opacity(0.45))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                Text(PathText.tilde(file.path))
                    .font(.system(size: 11.5, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    if let badge { Text(badge) }
                    if let used = file.lastUsed {
                        Text("usado " + used.formatted(.relative(presentation: .named)))
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            Text(ByteFormat.string(file.size)).font(.system(size: 12, weight: .semibold, design: .rounded))
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.plain)
            .help("Mostrar no Finder")
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct FinderFooter: View {
    @Bindable var model: FinderModel
    let files: [FoundFile]
    let chosenSet: Set<String>

    var body: some View {
        HStack {
            if !model.note.isEmpty {
                Text(model.note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            let chosen = files.filter { chosenSet.contains($0.path) }
            Button("Mover \(chosen.count) para o Lixo (\(ByteFormat.string(FinderModel.selectedSize(chosenSet, in: files))))") {
                model.trash(chosen.map(\.path))
            }
            .buttonStyle(ChipButtonStyle(active: true))
            .disabled(chosen.isEmpty || model.scanning)
        }
    }
}

private extension Set where Element == String {
    mutating func toggle(_ path: String) {
        if contains(path) { remove(path) } else { insert(path) }
    }
}

struct DuplicatesView: View {
    @Bindable var model: FinderModel

    private var groups: [DuplicateGroup] { model.result?.duplicates ?? [] }

    var body: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                FinderToolbar(model: model, summary: summary)
                Text("Arquivos idênticos byte a byte (a partir de 1 MB). A cópia mais antiga de cada grupo fica desmarcada para não sobrar nenhum grupo sem original. Pastas de sistema, Library e pastas de projetos não entram.")
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                if groups.isEmpty {
                    Text(model.scanning ? "Procurando..." : model.result == nil ? "Clique em Procurar." : "Nenhum duplicado encontrado.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(groups) { group in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(group.files.count) cópias de \(ByteFormat.string(group.size)) · \(ByteFormat.string(group.reclaimable)) a liberar")
                                        .font(.system(size: 12, weight: .semibold))
                                    ForEach(Array(group.files.enumerated()), id: \.element.id) { index, file in
                                        FileLine(file: file, checked: model.selection.contains(file.path),
                                                 toggle: { model.selection.toggle(file.path) },
                                                 badge: index == 0 ? "mais antiga" : nil)
                                    }
                                }
                            }
                        }
                    }
                    FinderFooter(model: model, files: groups.flatMap(\.files), chosenSet: model.selection)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
    }

    private var summary: String {
        guard let result = model.result else { return "" }
        let total = groups.reduce(0) { $0 + $1.reclaimable }
        return "\(groups.count) grupos · \(ByteFormat.string(total)) repetidos" + (result.truncated ? " · busca parcial" : "")
    }
}

struct LargeFilesView: View {
    @Bindable var model: FinderModel

    private var files: [FoundFile] { model.result?.large ?? [] }

    var body: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                FinderToolbar(model: model, summary: summary)
                Text("Arquivos acima de 100 MB que ninguém abriu nem mudou nos últimos 6 meses. Nada vem marcado: escolha o que pode ir.")
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                if files.isEmpty {
                    Text(model.scanning ? "Procurando..." : model.result == nil ? "Clique em Procurar." : "Nenhum arquivo grande esquecido.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(files) { file in
                                FileLine(file: file, checked: model.largeSelection.contains(file.path),
                                         toggle: { model.largeSelection.toggle(file.path) })
                            }
                        }
                    }
                    FinderFooter(model: model, files: files, chosenSet: model.largeSelection)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
    }

    private var summary: String {
        guard model.result != nil else { return "" }
        return "\(files.count) arquivos · \(ByteFormat.string(files.reduce(0) { $0 + $1.size }))"
    }
}

// MARK: - Purge and installer previews

/// Streams `sc <command> --dry-run` as a read-only preview. The cleanup
/// itself runs in Terminal, where the CLI's own menu and confirmation decide.
@Observable
final class PreviewModel {
    let command: String
    private(set) var lines: [String] = []
    private(set) var running = false
    private(set) var ran = false
    private var task: Task<Void, Never>?

    init(command: String) { self.command = command }

    func run(engine: SCEngine) {
        task?.cancel()
        lines = []
        running = true
        let command = command
        task = Task { @MainActor in
            do {
                for try await line in engine.stream([command, "--dry-run"], environment: ["NO_COLOR": "1"]) {
                    let clean = PTYSession.strip(line).trimmingCharacters(in: .whitespaces)
                    if !clean.isEmpty { lines.append(clean) }
                }
            } catch {
                if !Task.isCancelled { lines.append(error.localizedDescription) }
            }
            running = false
            ran = true
        }
    }
}

struct PreviewView: View {
    @Bindable var model: PreviewModel
    let title: String
    let detail: String
    let action: String
    @Environment(SCEngine.self) private var engine

    var body: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if model.running {
                        ProgressView().controlSize(.small)
                    } else {
                        Button { model.run(engine: engine) } label: {
                            Label(model.ran ? "Ver de novo" : "Ver prévia", systemImage: "eye")
                        }
                        .buttonStyle(ChipButtonStyle())
                    }
                    Button { engine.openInTerminal([model.command]) } label: {
                        Label(action, systemImage: "terminal")
                    }
                    .buttonStyle(ChipButtonStyle(active: true))
                }
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if model.lines.isEmpty {
                            Text(model.running ? "Procurando..." : "A prévia só lista; nada é apagado.")
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        ForEach(Array(model.lines.enumerated()), id: \.offset) { _, line in
                            Text(line).textSelection(.enabled)
                        }
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .task { if !model.ran && !model.running { model.run(engine: engine) } }
    }
}
