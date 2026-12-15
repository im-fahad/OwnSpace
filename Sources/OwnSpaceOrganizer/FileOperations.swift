import Foundation

public enum FileOperationKind: String, Codable, Sendable {
    case move, copy, trash, delete
}

/// One step of a plan, before it runs.
public struct PlannedOperation: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let source: URL
    /// The full path the file should end up at. A clash with an existing file adds " (2)" and so on.
    public let destination: URL
    public let kind: FileOperationKind
    /// The folder it lands in as the preview shows it, such as "2024 / 03 March".
    public let group: String
    public let size: Int64

    public init(source: URL, destination: URL, kind: FileOperationKind, group: String, size: Int64) {
        self.id = UUID()
        self.source = source
        self.destination = destination
        self.kind = kind
        self.group = group
        self.size = size
    }
}

/// One step that ran, with where the file actually went: after a name clash, or in the Trash.
public struct JournalOperation: Codable, Hashable, Sendable {
    public let kind: FileOperationKind
    public let source: String
    public let destination: String

    public init(kind: FileOperationKind, source: String, destination: String) {
        self.kind = kind
        self.source = source
        self.destination = destination
    }
}

/// A finished run, kept in History so it can be undone.
public struct JournalEntry: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let date: Date
    public let title: String
    public var operations: [JournalOperation]
    /// Folders the run created, removed again by Undo when they are left empty.
    public var createdFolders: [String]
    public var undone: Bool

    /// Also for runs done outside the organizers, such as a cleanup, so History can undo them too.
    public init(
        id: UUID = UUID(), date: Date = Date(), title: String, operations: [JournalOperation],
        createdFolders: [String] = [], undone: Bool = false
    ) {
        self.id = id
        self.date = date
        self.title = title
        self.operations = operations
        self.createdFolders = createdFolders
        self.undone = undone
    }

    public func count(_ kind: FileOperationKind) -> Int { operations.filter { $0.kind == kind }.count }

    /// Files deleted for good cannot come back; everything else can.
    public var canUndo: Bool { !undone && operations.contains { $0.kind != .delete } }
}

public struct OperationFailure: Hashable, Sendable {
    public let path: String
    public let message: String
}

public struct ExecutionReport: Sendable {
    public let entry: JournalEntry
    public let failures: [OperationFailure]
    public let cancelled: Bool
}

public struct UndoReport: Sendable {
    public let restored: Int
    public let failures: [OperationFailure]
    /// Steps that could not be undone, such as files on a drive that is not connected, in their
    /// original order. Kept in History so Undo can be tried again later.
    public let remaining: [JournalOperation]
}

public enum FileOperationExecutor {
    /// Runs the plan in order. A failed step is reported and skipped; the rest still run. When the
    /// task is cancelled it stops between files, and the steps already done are still journaled.
    /// Files in folders macOS or apps manage are refused, whatever the plan says.
    public static func execute(
        _ operations: [PlannedOperation],
        title: String,
        onProgress: ((Int, Int) -> Void)? = nil
    ) -> ExecutionReport {
        let fm = FileManager.default
        let protected = FolderSafety.protectedPaths(home: fm.homeDirectoryForCurrentUser)
        var done: [JournalOperation] = []
        var created: [String] = []
        var failures: [OperationFailure] = []
        var cancelled = false

        for (index, operation) in operations.enumerated() {
            if Task.isCancelled {
                cancelled = true
                break
            }
            do {
                guard !FolderSafety.isProtected(operation.source.path, in: protected),
                      !FolderSafety.isProtected(operation.destination.path, in: protected)
                else { throw OrganizerError.protectedFolder }

                switch operation.kind {
                case .trash:
                    var trashed: NSURL?
                    try fm.trashItem(at: operation.source, resultingItemURL: &trashed)
                    done.append(JournalOperation(kind: .trash, source: operation.source.path, destination: (trashed as URL?)?.path ?? ""))
                case .delete:
                    try fm.removeItem(at: operation.source)
                    done.append(JournalOperation(kind: .delete, source: operation.source.path, destination: ""))
                case .move, .copy:
                    created += try makeFolder(operation.destination.deletingLastPathComponent())
                    let target = freeName(for: operation.destination)
                    if operation.kind == .move {
                        try fm.moveItem(at: operation.source, to: target)
                    } else {
                        try fm.copyItem(at: operation.source, to: target)
                    }
                    done.append(JournalOperation(kind: operation.kind, source: operation.source.path, destination: target.path))
                }
            } catch {
                failures.append(OperationFailure(path: operation.source.path, message: message(for: error, operation.source)))
            }
            onProgress?(index + 1, operations.count)
        }

        let entry = JournalEntry(id: UUID(), date: Date(), title: title, operations: done, createdFolders: created, undone: false)
        return ExecutionReport(entry: entry, failures: failures, cancelled: cancelled)
    }

    /// Puts moved and trashed files back and moves copies to the Trash, newest step first. A file
    /// whose original place is taken again is left where it is and reported.
    public static func undo(_ entry: JournalEntry, onProgress: ((Int, Int) -> Void)? = nil) -> UndoReport {
        let fm = FileManager.default
        var restored = 0
        var failures: [OperationFailure] = []
        var remaining: [JournalOperation] = []
        let steps = Array(entry.operations.reversed())

        for (index, step) in steps.enumerated() {
            defer { onProgress?(index + 1, steps.count) }
            let original = URL(filePath: step.source)
            let current = URL(filePath: step.destination)
            do {
                switch step.kind {
                case .delete:
                    continue
                case .copy:
                    guard fm.fileExists(atPath: step.destination) else { continue }
                    try fm.trashItem(at: current, resultingItemURL: nil)
                case .move, .trash:
                    guard !step.destination.isEmpty, fm.fileExists(atPath: step.destination) else {
                        throw OrganizerError.missing(current.lastPathComponent)
                    }
                    guard !fm.fileExists(atPath: step.source) else { throw OrganizerError.occupied(original.lastPathComponent) }
                    _ = try makeFolder(original.deletingLastPathComponent())
                    try fm.moveItem(at: current, to: original)
                }
                restored += 1
            } catch {
                failures.append(OperationFailure(path: step.source, message: message(for: error, original)))
                remaining.insert(step, at: 0)
            }
        }

        // Deepest first, so a parent is empty by the time its turn comes.
        for folder in entry.createdFolders.sorted(by: { $0.count > $1.count }) {
            let contents = (try? fm.contentsOfDirectory(atPath: folder)) ?? ["?"]
            if contents.allSatisfy({ $0 == ".DS_Store" }) { try? fm.removeItem(atPath: folder) }
        }
        return UndoReport(restored: restored, failures: failures, remaining: remaining)
    }

    /// Creates the folder and any missing parents, returning the ones it created.
    static func makeFolder(_ folder: URL) throws -> [String] {
        let fm = FileManager.default
        var missing: [String] = []
        var cursor = folder.standardizedFileURL
        var isDirectory: ObjCBool = false
        while !fm.fileExists(atPath: cursor.path, isDirectory: &isDirectory), cursor.path != "/" {
            missing.append(cursor.path)
            cursor.deleteLastPathComponent()
        }
        if !missing.isEmpty { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        return missing.reversed()
    }

    /// `url`, or "name (2).ext", "name (3).ext" and so on when something is already there.
    static func freeName(for url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let folder = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var number = 2
        while true {
            let name = ext.isEmpty ? "\(base) (\(number))" : "\(base) (\(number)).\(ext)"
            let candidate = folder.appending(path: name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            number += 1
        }
    }

    private static func message(for error: Error, _ url: URL) -> String {
        if let organizer = error as? OrganizerError { return organizer.description }
        return "\(url.lastPathComponent): \(error.localizedDescription)"
    }
}

enum OrganizerError: Error, CustomStringConvertible {
    case protectedFolder
    case missing(String)
    case occupied(String)

    var description: String {
        switch self {
        case .protectedFolder: "A folder macOS or an app manages was left alone."
        case .missing(let name): "\(name) is no longer where OwnSpace put it. If it is on an external drive, connect it."
        case .occupied(let name): "Something new is already at the original place of \(name)."
        }
    }
}

/// History, saved as JSON in Application Support so Undo still works after a restart.
public final class JournalStore {
    public let fileURL: URL
    public private(set) var entries: [JournalEntry] = []
    private let limit = 200

    public static var defaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appending(path: "OwnSpace/history.json")
    }

    public init(fileURL: URL = JournalStore.defaultURL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([JournalEntry].self, from: data) {
            entries = saved
        }
    }

    /// Newest first.
    public func add(_ entry: JournalEntry) {
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        save()
    }

    public func markUndone(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].undone = true
        save()
    }

    /// After a partial Undo: keeps only the steps still to undo.
    public func keepOnly(_ operations: [JournalOperation], in id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].operations = operations
        save()
    }

    public func removeAll() {
        entries = []
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: fileURL, options: .atomic)
        } catch {
            // History is a convenience; failing to save it must not stop the files from moving.
        }
    }
}
