import AppKit
import SwiftUI

@Observable
final class UpdatesModel {
    enum Phase: Equatable { case idle, checking, ready }

    enum RowState: Equatable {
        case idle
        case running(String)
        case done(String)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var updates: [AppUpdate] = []
    private(set) var checkedCount = 0
    private(set) var notes: [String] = []
    private(set) var lastChecked: Date?
    private(set) var states: [String: RowState] = [:]

    var brewUpdates: [AppUpdate] { updates.filter { $0.source == .homebrew && !isFinished($0) } }
    var anyRunning: Bool { states.values.contains { if case .running = $0 { true } else { false } } }

    func state(of update: AppUpdate) -> RowState { states[update.id] ?? .idle }

    private func isFinished(_ update: AppUpdate) -> Bool {
        if case .done = state(of: update) { return true }
        return false
    }

    @MainActor
    func check() async {
        guard phase != .checking else { return }
        phase = .checking
        var result = await AppUpdateChecker.check()
        if ProcessInfo.processInfo.environment["SPACECLEAN_DEMO_UPDATES"] == "1" {
            result.updates += Self.demoUpdates()
        }
        updates = result.updates
        checkedCount = result.checkedCount
        notes = result.notes
        states = [:]
        lastChecked = .now
        phase = .ready
    }

    /// Development aid: SPACECLEAN_DEMO_UPDATES=1 adds sample rows built from
    /// installed apps, to see the list without waiting for a real update.
    private static func demoUpdates() -> [AppUpdate] {
        let bundles = AppUpdateChecker.scanBundles()
        let sources: [AppUpdate.Source] = [.homebrew, .appStore, .sparkle]
        return bundles.prefix(3).enumerated().map { index, bundle in
            AppUpdate(id: "demo:" + bundle.path, name: bundle.name, path: bundle.path, source: sources[index],
                      installed: bundle.shortVersion, available: bundle.shortVersion + ".1",
                      caskToken: nil, storeURL: nil, notesURL: nil)
        }
    }

    /// Each source updates through its own official path.
    @MainActor
    func update(_ update: AppUpdate) {
        switch update.source {
        case .homebrew:
            upgradeCasks([update])
        case .appStore:
            if let url = update.storeURL { NSWorkspace.shared.open(url) }
            states[update.id] = .done("Aberto na App Store: clique em Atualizar lá.")
        case .sparkle:
            if let path = update.path {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
            }
            states[update.id] = .done("App aberto: use “Verificar atualizações” no menu dele.")
        }
    }

    @MainActor
    func upgradeAllHomebrew() {
        upgradeCasks(brewUpdates.filter { state(of: $0) == .idle || isFailed($0) })
    }

    private func isFailed(_ update: AppUpdate) -> Bool {
        if case .failed = state(of: update) { return true }
        return false
    }

    /// Runs `brew upgrade --cask` one cask at a time, so each row shows its own result.
    @MainActor
    private func upgradeCasks(_ casks: [AppUpdate]) {
        guard let brew = AppUpdateChecker.brewPath else { return }
        for cask in casks { states[cask.id] = .running("Na fila") }
        Task {
            for cask in casks {
                guard let token = cask.caskToken else { continue }
                states[cask.id] = .running("Atualizando pelo Homebrew...")
                let outcome = await Self.runStreaming(brew, ["upgrade", "--cask", token]) { line in
                    Task { @MainActor in self.states[cask.id] = .running(line) }
                }
                if outcome.status == 0 {
                    states[cask.id] = .done("Atualizado para \(cask.available).")
                } else {
                    let reason = outcome.lastLines.last { !$0.isEmpty } ?? "brew terminou com o código \(outcome.status)."
                    states[cask.id] = .failed(reason)
                }
            }
        }
    }

    private struct Outcome { let status: Int32; let lastLines: [String] }

    private static func runStreaming(_ executable: String, _ arguments: [String],
                                     onLine: @escaping @Sendable (String) -> Void) async -> Outcome {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = AppUpdateChecker.brewEnvironment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            let tail = LineTail()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty, let text = String(data: chunk, encoding: .utf8) else { return }
                for line in tail.add(text) { onLine(line) }
            }
            process.terminationHandler = { process in
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: Outcome(status: process.terminationStatus, lastLines: tail.lines))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: Outcome(status: -1, lastLines: [error.localizedDescription]))
            }
        }
    }
}

/// Keeps the last lines a command printed, without ANSI colors.
private final class LineTail: @unchecked Sendable {
    private let lock = NSLock()
    private var partial = ""
    private(set) var lines: [String] = []

    func add(_ text: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        partial += text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
        var complete = partial.components(separatedBy: .newlines)
        partial = complete.removeLast()
        let cleaned = complete.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        lines = Array((lines + cleaned).suffix(20))
        return cleaned
    }
}

struct UpdatesView: View {
    @Bindable var model: UpdatesModel
    let tabPicker: AnyView

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.unitsStyle = .full
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, 28)
                .padding(.top, 8)
                .padding(.bottom, 10)

            if model.phase == .idle || (model.phase == .checking && model.updates.isEmpty) {
                checking
            } else {
                list
            }
        }
        .task {
            if model.phase == .idle { await model.check() }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            tabPicker
            Button {
                Task { await model.check() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(model.phase == .checking ? 360 : 0))
                    .animation(model.phase == .checking ? .linear(duration: 1).repeatForever(autoreverses: false) : .default,
                               value: model.phase == .checking)
            }
            .buttonStyle(GlassIconButtonStyle(size: 34))
            .disabled(model.phase == .checking || model.anyRunning)
            .help("Procurar atualizações de novo")

            Spacer()

            if let date = model.lastChecked, model.phase == .ready {
                Text(Date.now.timeIntervalSince(date) < 60
                     ? "Verificado agora"
                     : "Verificado " + Self.relative.localizedString(for: date, relativeTo: .now))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    private var checking: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("Procurando atualizações...")
                .font(.system(size: 13, weight: .semibold))
            Text("Homebrew, App Store e os apps com atualizador próprio.")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                header
                ForEach(model.notes, id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color(hex: 0xFFC56B))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }
                if model.updates.isEmpty {
                    upToDate
                } else {
                    ForEach(model.updates) { update in
                        UpdateRow(update: update, state: model.state(of: update)) {
                            model.update(update)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
    }

    private var header: some View {
        HStack {
            Text("Atualizações disponíveis").font(.system(size: 12, weight: .semibold))
            Text("\(model.updates.count)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            if model.phase == .checking {
                ProgressView().controlSize(.small).padding(.leading, 4)
            }
            Spacer()
            Text("\(model.checkedCount) apps verificados")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.5))
            if model.brewUpdates.count > 1 {
                Button {
                    model.upgradeAllHomebrew()
                } label: {
                    Label("Atualizar todos do Homebrew", systemImage: "arrow.down.circle")
                }
                .buttonStyle(ChipButtonStyle(active: true))
                .disabled(model.anyRunning)
                .padding(.leading, 6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private var upToDate: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 34))
                .foregroundStyle(Color(hex: 0x5FD38D))
            Text("Tudo em dia")
                .font(.system(size: 15, weight: .semibold))
            Text("Nenhum dos \(model.checkedCount) apps tem versão nova nas fontes verificadas.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

private struct UpdateRow: View {
    let update: AppUpdate
    let state: UpdatesModel.RowState
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(update.name).font(.system(size: 14, weight: .semibold))
                    Text(update.source.rawValue)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(sourceColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(sourceColor)
                }
                HStack(spacing: 5) {
                    Text(update.installed)
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold))
                    Text(update.available).foregroundStyle(Color(hex: 0x5FD38D))
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.6))
                if let detail {
                    Text(detail.text)
                        .font(.system(size: 11))
                        .foregroundStyle(detail.color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: GlassRadius.row, style: .continuous)
                .fill(.white.opacity(hovering ? 0.05 : 0))
        )
        .onHover { hovering = $0 }
        .contextMenu {
            if let path = update.path {
                Button("Mostrar no Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
            if let notes = update.notesURL {
                Button("Ver novidades") { NSWorkspace.shared.open(notes) }
            }
        }
    }

    private var icon: some View {
        Group {
            if let path = update.path {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
            } else {
                Image(systemName: "shippingbox.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(6)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: 38, height: 38)
    }

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .running:
            ProgressView().controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color(hex: 0x5FD38D))
        case .idle, .failed:
            Button(action: action) {
                Label(buttonTitle, systemImage: buttonIcon)
            }
            .buttonStyle(ChipButtonStyle(active: true))
        }
    }

    private var buttonTitle: String {
        if case .failed = state { return "Tentar de novo" }
        return switch update.source {
        case .homebrew: "Atualizar"
        case .appStore: "Abrir na App Store"
        case .sparkle: "Abrir o app"
        }
    }

    private var buttonIcon: String {
        switch update.source {
        case .homebrew: "arrow.down.circle"
        case .appStore: "bag"
        case .sparkle: "arrow.up.forward.app"
        }
    }

    private var sourceColor: Color {
        switch update.source {
        case .homebrew: Color(hex: 0xFFC56B)
        case .appStore: Color(hex: 0x7FB8FF)
        case .sparkle: Color(hex: 0xB78CFF)
        }
    }

    private var detail: (text: String, color: Color)? {
        switch state {
        case .idle: nil
        case .running(let line): (line, .white.opacity(0.55))
        case .done(let text): (text, Color(hex: 0x5FD38D))
        case .failed(let text): (text, Color(hex: 0xFF8A8A))
        }
    }
}
