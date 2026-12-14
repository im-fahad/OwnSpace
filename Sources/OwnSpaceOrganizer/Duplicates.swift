import CryptoKit
import Foundation

/// Files whose contents are byte-for-byte identical.
public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let size: Int64
    public let files: [ScannedFile]

    public init(id: String, size: Int64, files: [ScannedFile]) {
        self.id = id
        self.size = size
        self.files = files
    }

    public var extraCopies: Int { max(0, files.count - 1) }
    public var wastedBytes: Int64 { size * Int64(extraCopies) }
    /// True when the copies sit on more than one drive.
    public var spansDrives: Bool { Set(files.map { $0.volume ?? "" }).count > 1 }
}

public struct DuplicateScanProgress: Sendable {
    public enum Phase: Sendable {
        case sampling, verifying

        public var title: String {
            switch self {
            case .sampling: "Comparing files"
            case .verifying: "Checking full contents"
            }
        }
    }

    public let phase: Phase
    public let done: Int
    public let total: Int

    public var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
}

public enum DuplicateFinder {
    /// Files at most this big are fully compared by the first pass.
    static let sampleBytes = 64 * 1024

    /// Groups files with identical contents, most wasted space first. Only files of the same size
    /// are compared; then the first 64 KB; then, for the files still matching, everything.
    public static func findDuplicates(
        in files: [ScannedFile],
        onProgress: @escaping @Sendable (DuplicateScanProgress) -> Void = { _ in }
    ) async throws -> [DuplicateGroup] {
        let sameSize = Dictionary(grouping: files.filter { $0.size > 0 }, by: \.size)
            .values.filter { $0.count > 1 }.flatMap { $0 }
        guard !sameSize.isEmpty else { return [] }

        var groups: [DuplicateGroup] = []
        var needFullHash: [ScannedFile] = []
        let sampled = try await hash(sameSize, maxBytes: sampleBytes, phase: .sampling, onProgress: onProgress)
        for matches in Dictionary(grouping: sampled, by: \.key).values where matches.count > 1 {
            if matches[0].file.size <= Int64(sampleBytes) {
                groups.append(group(matches))
            } else {
                needFullHash += matches.map(\.file)
            }
        }

        let full = try await hash(needFullHash, maxBytes: nil, phase: .verifying, onProgress: onProgress)
        for matches in Dictionary(grouping: full, by: \.key).values where matches.count > 1 {
            groups.append(group(matches))
        }
        return groups.sorted { ($0.wastedBytes, $0.id) > ($1.wastedBytes, $1.id) }
    }

    struct Hashed: Sendable {
        let file: ScannedFile
        let digest: String
        var key: String { "\(file.size)-\(digest)" }
    }

    private static func group(_ matches: [Hashed]) -> DuplicateGroup {
        let files = matches.map(\.file).sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        return DuplicateGroup(id: matches[0].key, size: matches[0].file.size, files: files)
    }

    /// Unreadable files are dropped rather than failing the whole scan.
    private static func hash(
        _ files: [ScannedFile],
        maxBytes: Int?,
        phase: DuplicateScanProgress.Phase,
        onProgress: @escaping @Sendable (DuplicateScanProgress) -> Void
    ) async throws -> [Hashed] {
        let total = files.count
        guard total > 0 else { return [] }
        let step = max(1, total / 200)
        onProgress(DuplicateScanProgress(phase: phase, done: 0, total: total))
        let hashed = try await ConcurrentWork.map(files, limit: 8, onProgress: { done in
            if done % step == 0 || done == total { onProgress(DuplicateScanProgress(phase: phase, done: done, total: total)) }
        }) { file -> Hashed? in
            do {
                return Hashed(file: file, digest: try FileHasher.sha256(of: file.url, maxBytes: maxBytes))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return nil
            }
        }
        try Task.checkCancellation()
        return hashed
    }
}

public enum FileHasher {
    /// SHA-256 of the file, or of its first `maxBytes`, as hex. Reads 1 MB at a time.
    public static func sha256(of url: URL, maxBytes: Int? = nil) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var remaining = maxBytes ?? Int.max
        while remaining > 0 {
            if Task.isCancelled { throw CancellationError() }
            let chunk = try autoreleasepool { try handle.read(upToCount: min(1 << 20, remaining)) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
            remaining -= chunk.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Which copy in a group stays where it is.
public enum KeepRule: String, CaseIterable, Identifiable, Sendable {
    case oldest, newest, shortestPath

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .oldest: "Oldest copy"
        case .newest: "Newest copy"
        case .shortestPath: "Shortest path"
        }
    }

    /// The copy to keep. With a preferred folder, copies inside it win and the rule picks among them.
    public func keeper(in files: [ScannedFile], preferringPath preferred: String? = nil) -> ScannedFile? {
        var pool = files
        if let preferred {
            let inside = files.filter { $0.url.path.hasPrefix(preferred + "/") }
            if !inside.isEmpty { pool = inside }
        }
        switch self {
        case .oldest:
            return pool.min {
                ($0.earliestDate ?? .distantFuture, $0.url.path.count, $0.url.path)
                    < ($1.earliestDate ?? .distantFuture, $1.url.path.count, $1.url.path)
            }
        case .newest:
            return pool.min {
                ($0.modified ?? .distantPast, $1.url.path.count, $1.url.path)
                    > ($1.modified ?? .distantPast, $0.url.path.count, $0.url.path)
            }
        case .shortestPath:
            return pool.min { ($0.url.path.count, $0.url.path) < ($1.url.path.count, $1.url.path) }
        }
    }
}

/// What happens to the copies that are not kept.
public enum DuplicateAction: String, CaseIterable, Identifiable, Sendable {
    case moveToFolder, trash, delete

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .moveToFolder: "Move to a folder"
        case .trash: "Move to the Trash"
        case .delete: "Delete permanently"
        }
    }

    public var verb: String {
        switch self {
        case .moveToFolder: "Move"
        case .trash: "Trash"
        case .delete: "Delete"
        }
    }
}

public enum DuplicatePlanner {
    /// Where extra copies go by default. Scans skip folders with this name, so they are not found again.
    public static let folderName = "_Duplicates"

    /// One operation per copy that is not kept. Moved copies keep their path below the scanned folder,
    /// under a folder named after it, so it is clear where each came from.
    public static func plan(
        _ groups: [DuplicateGroup],
        keepers: [String: String],
        roots: [URL],
        action: DuplicateAction,
        destination: URL?
    ) -> [PlannedOperation] {
        let rootPaths = roots.map(FolderScanner.canonicalPath).sorted { $0.count > $1.count }
        var operations: [PlannedOperation] = []
        for group in groups {
            let keep = keepers[group.id] ?? group.files.first?.url.path
            for file in group.files where file.url.path != keep {
                switch action {
                case .moveToFolder:
                    guard let destination else { continue }
                    let target = destination.appending(path: relativePath(of: file.url, under: rootPaths))
                    operations.append(PlannedOperation(source: file.url, destination: target, kind: .move, group: group.id, size: file.size))
                case .trash:
                    operations.append(PlannedOperation(source: file.url, destination: file.url, kind: .trash, group: group.id, size: file.size))
                case .delete:
                    operations.append(PlannedOperation(source: file.url, destination: file.url, kind: .delete, group: group.id, size: file.size))
                }
            }
        }
        return operations
    }

    /// "Pictures/2019/a.jpg" for /Users/me/Pictures/2019/a.jpg scanned from /Users/me/Pictures.
    static func relativePath(of url: URL, under roots: [String]) -> String {
        let path = url.path
        for root in roots where path.hasPrefix(root + "/") {
            return (root as NSString).lastPathComponent + "/" + path.dropFirst(root.count + 1)
        }
        return url.lastPathComponent
    }
}
