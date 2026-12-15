import Foundation

public struct CleanFailure: Sendable {
    public let url: URL
    public let message: String
}

/// One thing the cleaner removed, so History can put it back.
public struct CleanOperation: Hashable, Sendable {
    public let source: URL
    /// Where it went in the Trash. Nil when it was deleted for good.
    public let trashedTo: URL?
}

public struct CleanResult: Sendable {
    public var freed: Int64 = 0
    /// Bytes moved to the Trash: they free up only once the Trash is emptied.
    public var trashed: Int64 = 0
    public var failures: [CleanFailure] = []
    public var operations: [CleanOperation] = []
    /// Items left alone because an app that uses them opened after the scan.
    public var skipped: [CleanupItem] = []

    public init() {}
}

public enum Cleaner {
    /// Moves a file or folder to the Trash and returns where it went.
    public typealias Trash = (URL) throws -> URL?

    /// Moves items to the Trash, except ones already in it, which are deleted. An item that goes only in
    /// part loses just its listed parts.
    ///
    /// Refuses anything outside the category folders and anything that is, or may hold, kept work, so
    /// a bad or stale item can never reach other files. An item the scan found safe whose app has opened
    /// since is skipped: nobody chose to clear an open app's cache. One the user ticked while it was
    /// marked as in use goes ahead.
    public static func clean(
        _ items: [CleanupItem],
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        running: [RunningApp] = [],
        trash: Trash = moveToTrash
    ) -> CleanResult {
        let fm = FileManager.default
        var result = CleanResult()

        for item in items {
            guard isInsideCategoryFolder(item.url, of: item.category, home: home) else {
                result.failures.append(CleanFailure(url: item.url, message: "Outside the folders OwnSpace cleans"))
                continue
            }
            if item.caution == nil, AppUsage.app(using: item.name, in: item.category, running: running) != nil {
                result.skipped.append(item)
                continue
            }
            let whole = item.parts.isEmpty
            for target in whole ? [item.url] : item.parts {
                guard whole || isInside(target, item.url), isInsideCategoryFolder(target, of: item.category, home: home) else {
                    result.failures.append(CleanFailure(url: target, message: "Outside the folders OwnSpace cleans"))
                    continue
                }
                guard !mayHoldKeptWork(target, of: item.category, home: home) else {
                    result.failures.append(CleanFailure(url: target, message: "Holds work OwnSpace keeps"))
                    continue
                }
                let size = whole ? item.size : Scanner.freedSize(of: target)
                do {
                    if item.category.deletesPermanently {
                        try fm.removeItem(at: target)
                        result.freed += size
                        result.operations.append(CleanOperation(source: target, trashedTo: nil))
                    } else {
                        let trashedTo = try trash(target)
                        result.trashed += size
                        result.operations.append(CleanOperation(source: target, trashedTo: trashedTo))
                    }
                } catch {
                    result.failures.append(CleanFailure(url: target, message: error.localizedDescription))
                }
            }
        }
        return result
    }

    public static func moveToTrash(_ url: URL) throws -> URL? {
        var trashed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
        return trashed as URL?
    }

    static func isInsideCategoryFolder(_ url: URL, of category: JunkCategory, home: URL) -> Bool {
        category.folders.contains { isInside(url, home.appending(path: $0, directoryHint: .isDirectory)) }
    }

    /// Whether `url` is strictly inside `folder`, once `..` and `.` are resolved.
    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let dir = folder.standardizedFileURL.path
        let prefix = dir.hasSuffix("/") ? dir : dir + "/"
        return path.hasPrefix(prefix) && path.count > prefix.count
    }

    /// Whether `url` is kept work or a folder that may hold some.
    static func mayHoldKeptWork(_ url: URL, of category: JunkCategory, home: URL) -> Bool {
        let path = url.standardizedFileURL.path
        for folder in category.folders {
            let dir = home.appending(path: folder, directoryHint: .isDirectory).standardizedFileURL.path
            let prefix = dir.hasSuffix("/") ? dir : dir + "/"
            guard path.hasPrefix(prefix) else { continue }
            let names = path.dropFirst(prefix.count).split(separator: "/").map(String.init)
            return category.keptPattern(matching: names) != nil || category.leadsToKept(names)
        }
        return false
    }
}
