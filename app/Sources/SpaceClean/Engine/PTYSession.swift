import Darwin
import Foundation

/// Runs the CLI on a pseudo-terminal owned by the app, for the one command
/// that only takes its confirmation from a terminal: `sc uninstall`. The CLI
/// keeps every protection it has in Terminal; the app shows what it prints and
/// sends a key (Enter or ESC) only when the person clicks the matching button.
final class PTYSession: @unchecked Sendable {
    private let process = Process()
    private var master: Int32 = -1
    private let lock = NSLock()

    /// Called on the main queue with each chunk of text, control codes removed.
    var onOutput: ((String) -> Void)?
    /// Called on the main queue with the exit status.
    var onExit: ((Int32) -> Void)?

    func start(executable: URL, arguments: [String], environment: [String: String]) throws {
        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        var size = winsize(ws_row: 50, ws_col: 140, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&masterFD, &slaveFD, nil, nil, &size) == 0 else {
            throw SCError.failed(status: -1)
        }
        master = masterFD
        let slave = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = slave
        process.standardOutput = slave
        process.standardError = slave

        let reader = FileHandle(fileDescriptor: masterFD, closeOnDealloc: false)
        reader.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let text = Self.strip(String(decoding: data, as: UTF8.self))
            DispatchQueue.main.async { self?.onOutput?(text) }
        }
        process.terminationHandler = { [weak self] proc in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                reader.readabilityHandler = nil
                self?.closeMaster()
                self?.onExit?(proc.terminationStatus)
            }
        }
        try process.run()
        // The child holds its own copy; the app keeps only the master side.
        try? slave.close()
    }

    /// Sends keys to the CLI as if typed: "\r" for Enter, "\u{1b}" for ESC.
    func send(_ keys: String) {
        lock.lock()
        defer { lock.unlock() }
        guard master >= 0 else { return }
        let bytes = Array(keys.utf8)
        _ = bytes.withUnsafeBufferPointer { write(master, $0.baseAddress, $0.count) }
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    private func closeMaster() {
        lock.lock()
        defer { lock.unlock() }
        if master >= 0 {
            close(master)
            master = -1
        }
    }

    /// Drops ANSI escape sequences and turns carriage returns into newlines.
    static func strip(_ text: String) -> String {
        var s = text.replacingOccurrences(of: #"\u{1B}\[[0-9;?]*[A-Za-z]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\u{1B}\][^\u{07}]*\u{07}"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\u{1B}", with: "")
        return s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}

extension SCEngine {
    /// Starts `sc <arguments>` on a pseudo-terminal (see PTYSession).
    func startOnTerminal(_ arguments: [String]) throws -> PTYSession {
        guard let url = executableURL else { throw SCError.missingCLI }
        var env = ProcessInfo.processInfo.environment
        env["SPACECLEAN_LANG"] = env["SPACECLEAN_LANG"] ?? "pt"
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        let extra = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = [env["PATH"], extra].compactMap { $0 }.joined(separator: ":")
        let session = PTYSession()
        try session.start(executable: url, arguments: arguments, environment: env)
        return session
    }
}
