import AppKit
import Foundation
import Observation

/// Runs the `spaceclean` command line, which does all the real work.
/// Cleaning, optimizing and uninstalling are the CLI's, with the same
/// protections it has in Terminal. The app itself only moves to the Trash
/// what the person picked on its own screens (leftovers of removed apps,
/// duplicates, large old files), logs each one like the CLI does, and can put
/// it back from the History screen.
@Observable
final class SCEngine {
    private(set) var executableURL: URL?

    init() {
        executableURL = Self.locateExecutable()
    }

    /// Where the CLI may be, in order: SPACECLEAN_PATH, the install locations,
    /// then the repository this app was built from (development builds).
    static func locateExecutable() -> URL? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let custom = ProcessInfo.processInfo.environment["SPACECLEAN_PATH"], !custom.isEmpty {
            candidates.append(custom)
        }
        let home = fm.homeDirectoryForCurrentUser.path
        candidates += [
            "\(home)/.local/bin/spaceclean",
            "/opt/homebrew/bin/spaceclean",
            "/usr/local/bin/spaceclean",
        ]
        // app/Sources/SpaceClean/Engine/SCEngine.swift -> repository root
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Engine
            .deletingLastPathComponent() // SpaceClean
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // app
            .deletingLastPathComponent() // repository
        candidates.append(repoRoot.appendingPathComponent("spaceclean").path)
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["SPACECLEAN_LANG"] = env["SPACECLEAN_LANG"] ?? "pt"
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        // Apps started from Finder get a minimal PATH; the CLI needs brew, go and friends.
        let extra = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = [env["PATH"], extra].compactMap { $0 }.joined(separator: ":")
        // With the one-time authorization installed, the CLI's sudo steps go
        // to the Space Clean runner and need no password.
        if FileManager.default.fileExists(atPath: PrivilegedRunner.installedPath),
           let shim = PrivilegedRunner.shimDirectory() {
            env["PATH"] = shim + ":" + (env["PATH"] ?? "")
        }
        return env
    }

    /// Runs the CLI without a terminal and streams each output line.
    func stream(_ arguments: [String], environment extra: [String: String] = [:]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            guard let url = executableURL else {
                continuation.finish(throwing: SCError.missingCLI)
                return
            }
            let process = Process()
            process.executableURL = url
            process.arguments = arguments
            process.environment = environment.merging(extra) { _, new in new }
            process.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            let buffer = LineBuffer()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { return }
                for line in buffer.append(data) {
                    continuation.yield(line)
                }
            }
            process.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                for line in buffer.append(rest) + buffer.flush() {
                    continuation.yield(line)
                }
                if proc.terminationStatus == 0 {
                    continuation.finish()
                } else {
                    continuation.finish(throwing: SCError.failed(status: proc.terminationStatus))
                }
            }
            continuation.onTermination = { _ in
                if process.isRunning { process.terminate() }
            }
            do {
                try process.run()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }

    /// Runs the CLI and returns its whole standard output.
    func output(_ arguments: [String]) async throws -> Data {
        guard let url = executableURL else { throw SCError.missingCLI }
        let env = environment
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = url
                process.arguments = arguments
                process.environment = env
                process.standardInput = FileHandle.nullDevice
                let out = Pipe()
                process.standardOutput = out
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    let data = out.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 || !data.isEmpty {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: SCError.failed(status: process.terminationStatus))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func json<T: Decodable>(_ type: T.Type, _ arguments: [String]) async throws -> T {
        let data = try await output(arguments)
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Opens Terminal with the command, so the CLI can ask for confirmation
    /// and for the password itself. With `authenticateFirst`, sudo asks for the
    /// password (or Touch ID) up front, and the command then reuses that
    /// session in the same Terminal window, as the CLI suggests for a full
    /// preview. Nothing is granted beyond sudo's usual few minutes.
    func openInTerminal(_ arguments: [String], authenticateFirst: Bool = false) {
        guard let url = executableURL else { return }
        let quoted = ([url.path] + arguments).map(Self.shellQuote).joined(separator: " ")
        // With the Space Clean runner authorized, the CLI's privileged steps
        // need no password, so asking sudo for one up front would be noise.
        let run = authenticateFirst && PrivilegedRunner.status() != .ready
            ?"echo 'O Space Clean precisa da senha de administrador para ver os caches do sistema.'\nsudo -v && \(quoted)"
            : quoted
        let script = """
        #!/bin/bash
        clear
        \(run)
        echo
        read -r -p "Pressione Enter para fechar esta janela... " _
        """
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("space-clean-\(UUID().uuidString).command")
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        } catch {
            NSSound.beep()
        }
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

enum SCError: LocalizedError {
    case missingCLI
    case failed(status: Int32)

    var errorDescription: String? {
        switch self {
        case .missingCLI: "O comando spaceclean não foi encontrado."
        case let .failed(status): "O comando terminou com erro (código \(status))."
        }
    }
}

/// Splits streamed bytes into lines and drops terminal control sequences.
private final class LineBuffer: @unchecked Sendable {
    private var pending = Data()
    private let lock = NSLock()

    func append(_ data: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        pending.append(data)
        var lines: [String] = []
        while let index = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let lineData = pending[pending.startIndex..<index]
            pending.removeSubrange(pending.startIndex...index)
            let line = Self.clean(String(decoding: lineData, as: UTF8.self))
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append(line)
            }
        }
        return lines
    }

    func flush() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let line = Self.clean(String(decoding: pending, as: UTF8.self))
        pending.removeAll()
        return line.trimmingCharacters(in: .whitespaces).isEmpty ? [] : [line]
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(
            of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]",
            with: "",
            options: .regularExpression
        )
    }
}
