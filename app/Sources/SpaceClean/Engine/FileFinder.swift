import CryptoKit
import Foundation

/// A file found by `FileFinder`.
struct FoundFile: Identifiable, Hashable, Sendable {
    let path: String
    let size: Int64
    let lastUsed: Date?
    var id: String { path }
}

/// Files that are the same byte for byte. The first one is the oldest copy.
struct DuplicateGroup: Identifiable, Hashable, Sendable {
    let files: [FoundFile]
    var id: String { files.map(\.path).joined(separator: "|") }
    var size: Int64 { files.first?.size ?? 0 }
    /// Space given back if every copy but one goes.
    var reclaimable: Int64 { size * Int64(max(files.count - 1, 0)) }
}

/// Walks a folder for large files nobody opened in a while and for exact
/// duplicates. Nothing here deletes; the views move what the person picks to
/// the Trash through `FileFinder.trash`, so it can be put back.
enum FileFinder {
    /// Folders never walked: system data, app data, the Trash, and package
    /// contents (an app or a library is one item, not its files).
    static let skippedNames: Set<String> = [
        "Library", ".Trash", ".git", "node_modules", ".npm", ".cache", ".cargo", ".rustup",
        ".gradle", ".m2", ".pub-cache", ".docker", ".orbstack", "Pods", "DerivedData",
    ]

    struct Options: Sendable {
        var minimumLargeSize: Int64 = 100 * 1_000_000
        var notUsedFor: TimeInterval = 180 * 86_400
        var minimumDuplicateSize: Int64 = 1_000_000
        var now = Date()
        var limit = 500_000
    }

    struct Result: Sendable {
        var large: [FoundFile] = []
        var duplicates: [DuplicateGroup] = []
        var scanned = 0
        var truncated = false
    }

    static func scan(root: String, options: Options = Options(),
                     isCancelled: @Sendable () -> Bool = { false }) -> Result {
        var result = Result()
        var bySize: [Int64: [FoundFile]] = [:]
        // Hard links are one file under several names: trashing one frees
        // nothing, so only the first name of each file joins the duplicates.
        var seenFiles: Set<String> = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                                      .contentAccessDateKey, .contentModificationDateKey, .isPackageKey,
                                      .isDirectoryKey]
        guard let walker = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants], errorHandler: { _, _ in true }
        ) else { return result }

        for case let url as URL in walker {
            if isCancelled() { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                if skippedNames.contains(url.lastPathComponent) || url.path.contains("/Library/CloudStorage/") {
                    walker.skipDescendants()
                }
                continue
            }
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            result.scanned += 1
            if result.scanned >= options.limit {
                result.truncated = true
                break
            }
            let size = Int64(values.fileSize ?? 0)
            let used = [values.contentAccessDate, values.contentModificationDate].compactMap { $0 }.max()
            let file = FoundFile(path: url.path, size: size, lastUsed: used)
            if size >= options.minimumLargeSize,
               used.map({ options.now.timeIntervalSince($0) >= options.notUsedFor }) ?? true {
                result.large.append(file)
            }
            if size >= options.minimumDuplicateSize {
                var info = stat()
                let identity = lstat(url.path, &info) == 0 ? "\(info.st_dev):\(info.st_ino)" : url.path
                if seenFiles.insert(identity).inserted {
                    bySize[size, default: []].append(file)
                }
            }
        }

        result.large.sort { $0.size > $1.size }
        result.duplicates = duplicates(in: bySize, isCancelled: isCancelled)
        return result
    }

    /// Same size, then the same first and last 64 KB, then the same SHA-256.
    static func duplicates(in bySize: [Int64: [FoundFile]], isCancelled: @Sendable () -> Bool = { false }) -> [DuplicateGroup] {
        var groups: [DuplicateGroup] = []
        for (_, files) in bySize where files.count > 1 {
            if isCancelled() { break }
            let byEdges = Dictionary(grouping: files, by: { edgeHash($0.path) ?? "" })
            for edges in byEdges where !edges.key.isEmpty && edges.value.count > 1 {
                let byFull = Dictionary(grouping: edges.value, by: { fullHash($0.path) ?? "" })
                for full in byFull where !full.key.isEmpty && full.value.count > 1 {
                    let ordered = full.value.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
                    groups.append(DuplicateGroup(files: ordered))
                }
            }
        }
        return groups.sorted { $0.reclaimable > $1.reclaimable }
    }

    static func edgeHash(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let chunk = 64 * 1024
        var hasher = SHA256()
        // Partial and full hashes are only compared within one size, so the
        // edges alone are enough for the first pass.
        guard let head = try? handle.read(upToCount: chunk) else { return nil }
        hasher.update(data: head)
        if let end = try? handle.seekToEnd(), end > UInt64(chunk) {
            try? handle.seek(toOffset: end - UInt64(chunk))
            if let tail = try? handle.read(upToCount: chunk) { hasher.update(data: tail) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fullHash(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        // read(upToCount:) answers nil at the end of the file; only a thrown
        // error means the file could not be read.
        while true {
            let data: Data?
            do { data = try handle.read(upToCount: 1 << 20) } catch { return nil }
            guard let data, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Moves files to the Trash and logs each one, as the CLI does.
    static func trash(_ paths: [String]) -> (moved: [String], failed: [(String, String)]) {
        var moved: [String] = []
        var failed: [(String, String)] = []
        for path in paths {
            do {
                var trashed: NSURL?
                try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &trashed)
                OperationsLog.append("TRASHED", path, "Analisar")
                OperationsLog.deletion(path)
                if let trashed = trashed?.path { TrashIndex.record(original: path, trashed: trashed) }
                moved.append(path)
            } catch {
                failed.append((path, error.localizedDescription))
            }
        }
        return (moved, failed)
    }
}
