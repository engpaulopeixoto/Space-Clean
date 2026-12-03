import Foundation
import Observation

/// One line of a `--dry-run` preview: something the command would clean or do.
struct ScanItem: Identifiable {
    enum Kind { case action, attention }

    let id = UUID()
    let label: String
    let detail: String
    let bytes: Int64?
    let kind: Kind
}

/// A "➤ Section" block of the preview and its items.
struct ScanSection: Identifiable {
    let id = UUID()
    let name: String
    var items: [ScanItem] = []
    /// `sc clean` category key (SPACECLEAN_CLEAN_SKIP), nil for review-only.
    var key: String? { CleanCategory.key(forSection: name) }

    var bytes: Int64 { items.reduce(0) { $0 + ($1.bytes ?? 0) } }
}

/// Runs `sc clean --dry-run` or `sc optimize --dry-run` and turns its text
/// into sections and items as the lines arrive. Nothing here changes the Mac;
/// the real run happens in Terminal.
@Observable
final class ScanModel {
    enum Phase: Equatable {
        case idle, scanning, done
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var sections: [ScanSection] = []
    /// Lines the CLI prints before the first section, such as the sudo notice.
    private(set) var notes: [String] = []
    /// The CLI's own "Espaço potencial" summary, when it prints one.
    private(set) var summary: String?
    private(set) var startedAt: Date?
    /// Category keys the user left ticked for the real run.
    var selected: Set<String> = []
    private var task: Task<Void, Never>?

    var current: String? { sections.last?.name }
    /// The CLI said part of the preview needs sudo (the system caches).
    var needsAdmin: Bool { notes.contains { $0.contains("sudo") } }
    var filledSections: [ScanSection] { sections.filter { !$0.items.isEmpty } }
    var totalBytes: Int64 { sections.reduce(0) { $0 + $1.bytes } }
    var itemCount: Int { sections.reduce(0) { $0 + $1.items.count } }

    func start(engine: SCEngine, command: String) {
        task?.cancel()
        sections = []
        notes = []
        summary = nil
        selected = []
        startedAt = .now
        phase = .scanning
        task = Task { @MainActor in
            do {
                for try await line in engine.stream([command, "--dry-run"]) {
                    consume(line)
                }
                selected = Set(sections.compactMap { $0.items.isEmpty ? nil : $0.key })
                phase = Task.isCancelled ? .idle : .done
            } catch is CancellationError {
                phase = .idle
            } catch {
                phase = Task.isCancelled ? .idle : .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    func reset() {
        cancel()
        sections = []
        notes = []
        summary = nil
    }

    private func consume(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }

        if line.hasPrefix("➤") {
            sections.append(ScanSection(name: String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
            return
        }
        if let range = line.range(of: "Espaço potencial:") {
            summary = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return
        }
        guard let marker = line.first else { return }
        let body = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)

        if sections.isEmpty {
            if marker == "◎" { notes.append(body) }
            return
        }
        // ✓ is "nothing to clean" / "already fine"; detail lines under an item
        // (paths) start with ~ or /.
        guard marker == "○" || marker == "◎" || marker == "⊙" else { return }

        let parts = body.components(separatedBy: " · ")
        let label = parts[0]
        let detailText = parts.dropFirst().joined(separator: " · ")
        let bytes = ByteParse.lastSize(in: detailText)
        let item = ScanItem(
            label: label,
            detail: Self.readableDetail(detailText),
            bytes: bytes,
            kind: marker == "○" ? .action : .attention
        )
        // The Trash is emptied inside "User essentials"; the app offers it as
        // a category of its own, as `SPACECLEAN_CLEAN_SKIP=trash` can skip it.
        if label.hasPrefix("Lixeira") || label.hasPrefix("Trash") {
            if let index = sections.firstIndex(where: { $0.name == CleanCategory.trashSection }) {
                sections[index].items.append(item)
            } else {
                var trash = ScanSection(name: CleanCategory.trashSection)
                trash.items.append(item)
                sections.insert(trash, at: max(sections.count - 1, 0))
            }
            return
        }
        sections[sections.count - 1].items.append(item)
    }

    /// "12 items, 127.9MB prévia" -> "12 itens"; the size is shown on its own.
    static func readableDetail(_ text: String) -> String {
        var s = text
        if let regex = ByteParse.regex {
            s = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        for (from, to) in [("prévia", ""), ("liberaria", ""), (" items", " itens"), ("seria limpo", "será limpo"), ("seria esvaziada", "será esvaziada")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
    }
}

enum ByteParse {
    static let regex = try? NSRegularExpression(pattern: #"(\d+(?:[.,]\d+)?)\s?(TB|GB|MB|KB|B)\b"#)

    /// Last size in the text, in bytes (the CLI uses powers of 1000).
    static func lastSize(in text: String) -> Int64? {
        guard let regex,
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let numberRange = Range(match.range(at: 1), in: text),
              let unitRange = Range(match.range(at: 2), in: text),
              let value = Double(text[numberRange].replacingOccurrences(of: ",", with: "."))
        else { return nil }
        let multiplier: Double = switch text[unitRange] {
        case "TB": 1e12
        case "GB": 1e9
        case "MB": 1e6
        case "KB": 1e3
        default: 1
        }
        return Int64(value * multiplier)
    }
}
