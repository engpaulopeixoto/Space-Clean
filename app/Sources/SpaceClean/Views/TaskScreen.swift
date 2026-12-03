import SwiftUI

/// Shared screen for Limpar and Otimizar: preview with --dry-run inside the
/// app, then run the real command in Terminal.
struct TaskScreen: View {
    let section: AppSection
    let command: String
    let explanation: String
    let runLabel: String

    @Environment(SCEngine.self) private var engine
    @State private var lines: [String] = []
    @State private var running = false
    @State private var finished = false
    @State private var errorText: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScreenHeader(section: section)

            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(explanation)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button {
                            preview()
                        } label: {
                            Label(running ? "Analisando..." : "Ver prévia", systemImage: "eye")
                        }
                        .disabled(running)

                        if running {
                            Button("Parar") { task?.cancel() }
                            ProgressView().controlSize(.small)
                        }

                        Spacer()

                        Button {
                            engine.openInTerminal([command])
                        } label: {
                            Label(runLabel, systemImage: section.symbol)
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(section.tint)
                        .controlSize(.large)
                    }
                    Text("A execução real abre no Terminal, onde o Space-Clean pede confirmação e a senha de administrador quando precisar.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }

            OutputLog(lines: lines, placeholder: finished ? "Nada a mostrar." : "Clique em \"Ver prévia\" para ver o que seria feito, sem alterar nada.")
        }
        .padding(28)
        .onDisappear { task?.cancel() }
    }

    private func preview() {
        lines = []
        errorText = nil
        finished = false
        running = true
        task = Task {
            do {
                for try await line in engine.stream([command, "--dry-run"]) {
                    lines.append(line)
                }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { errorText = error.localizedDescription }
            }
            running = false
            finished = true
        }
    }
}

/// Scrolling, selectable output of a command.
struct OutputLog: View {
    let lines: [String]
    var placeholder: String

    var body: some View {
        Card {
            if lines.isEmpty {
                Text(placeholder)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                Text(line)
                                    .font(.system(.callout, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(index)
                            }
                        }
                    }
                    .onChange(of: lines.count) { _, count in
                        proxy.scrollTo(count - 1, anchor: .bottom)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

struct CleanView: View {
    var body: some View {
        TaskScreen(
            section: .clean,
            command: "clean",
            explanation: "Remove caches, logs, arquivos temporários e restos de apps já desinstalados. Itens protegidos pela sua lista de proteção nunca são apagados, e o que vai para a Lixeira pode ser recuperado.",
            runLabel: "Limpar agora"
        )
    }
}

struct OptimizeView: View {
    var body: some View {
        TaskScreen(
            section: .optimize,
            command: "optimize",
            explanation: "Atualiza caches e serviços do sistema (DNS, Spotlight, Finder, bancos de dados) e corrige problemas de manutenção seguros.",
            runLabel: "Otimizar agora"
        )
    }
}
