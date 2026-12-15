import Foundation

/// Why one-click cleaning leaves an item for the user to tick.
public enum Caution: Hashable, Sendable {
    /// An app that is open uses it.
    case inUse(String)
    /// What its folder holds needs a look first, such as Xcode archives.
    case note(String)

    public var message: String {
        switch self {
        case .inUse(let app): "\(app) is open. Quit it before clearing this, or it may misbehave."
        case .note(let text): text
        }
    }
}

/// One removable file or folder.
public struct CleanupItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let category: JunkCategory
    /// The bytes that cleaning it gives back. Less than it takes on disk when it shares files with
    /// something that stays, as pnpm's store does with the projects that use it.
    public let size: Int64
    /// What goes when only part of the item does: everything but the work it keeps, or only its old
    /// logs. Empty when all of it goes.
    public let parts: [URL]
    /// What stays of it, for its row, such as "Keeps the IDE's Local History".
    public let note: String?
    /// Why one-click cleaning leaves it for the user to tick. Nil when it is safe to clean in one go.
    public let caution: Caution?

    public init(
        url: URL, category: JunkCategory, size: Int64,
        parts: [URL] = [], note: String? = nil, caution: Caution? = nil
    ) {
        self.url = url
        self.category = category
        self.size = size
        self.parts = parts
        self.note = note
        self.caution = caution
    }

    public var name: String { url.lastPathComponent }

    /// The name, with the tool in front where the folder alone says little: "Gradle 8.13", not "8.13".
    public var title: String {
        let parent = url.deletingLastPathComponent().path
        guard let tool = category.toolNames.first(where: { parent.hasSuffix("/" + $0.key) })?.value else { return name }
        return "\(tool) \(name)"
    }
}

/// What a scan found, plus the folders it could not read.
public struct ScanResult: Sendable {
    public var items: [CleanupItem] = []
    /// Folders that exist but were not readable, usually because Full Disk Access is off.
    public var unreadable: [URL] = []
    /// The categories those folders belong to.
    public var unreadableCategories: Set<JunkCategory> = []

    public init(items: [CleanupItem] = [], unreadable: [URL] = [], unreadableCategories: Set<JunkCategory> = []) {
        self.items = items
        self.unreadable = unreadable
        self.unreadableCategories = unreadableCategories
    }

    /// Whether a folder of the category could not be read, so its size says nothing about what is there.
    public func needsAccess(_ category: JunkCategory) -> Bool {
        unreadableCategories.contains(category)
    }

    public func items(in category: JunkCategory) -> [CleanupItem] {
        items.filter { $0.category == category }
    }

    public func size(of category: JunkCategory) -> Int64 {
        items(in: category).reduce(0) { $0 + $1.size }
    }

    public var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

    /// What one-click cleaning takes from these categories: every item without a caution that gives
    /// space back.
    public func oneClick(in categories: [JunkCategory]) -> [CleanupItem] {
        items.filter { categories.contains($0.category) && $0.caution == nil && $0.size > 0 }
    }
}

public enum Scanner {
    /// Lists every child of each category's folders with its size on disk, largest first. `running`
    /// is the apps open now: their caches and logs are marked as in use.
    public static func scan(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        categories: [JunkCategory] = JunkCategory.allCases,
        running: [RunningApp] = [],
        now: Date = Date()
    ) async -> ScanResult {
        var candidates: [(URL, JunkCategory, String)] = []
        var unreadable: [URL] = []
        var unreadableCategories: Set<JunkCategory> = []
        let fm = FileManager.default

        for category in categories {
            for folder in category.folders {
                let dir = home.appending(path: folder, directoryHint: .isDirectory)
                guard fm.fileExists(atPath: dir.path) else { continue }
                do {
                    let children = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                    for child in children where !category.skips(child.lastPathComponent, in: folder) {
                        candidates.append((child, category, folder))
                    }
                } catch {
                    unreadable.append(dir)
                    unreadableCategories.insert(category)
                }
            }
        }

        let items = await withTaskGroup(of: CleanupItem?.self) { group in
            for (url, category, folder) in candidates {
                group.addTask { item(at: url, category: category, folder: folder, running: running, now: now) }
            }
            var found: [CleanupItem] = []
            for await item in group {
                if let item { found.append(item) }
            }
            return found
        }

        return ScanResult(
            items: items.sorted { $0.size > $1.size }, unreadable: unreadable, unreadableCategories: unreadableCategories
        )
    }

    /// The item for one child of a category folder, or nil when nothing of it may go.
    static func item(at url: URL, category: JunkCategory, folder: String, running: [RunningApp], now: Date) -> CleanupItem? {
        let name = url.lastPathComponent
        let path = [name]
        if category.keptPattern(matching: path) != nil { return nil }
        let cutoff = category.minimumAge.map { now.addingTimeInterval(-$0) }

        var parts: [URL] = []
        var note: String?
        let use: DiskUse
        let values = try? url.resourceValues(forKeys: Set(walkKeys))
        let isFolder = values?.isDirectory == true && values?.isSymbolicLink != true

        if !isFolder || (cutoff == nil && !category.leadsToKept(path)) {
            if let cutoff, (values?.contentModificationDate ?? .distantPast) > cutoff { return nil }
            use = diskUse(of: [url])
        } else {
            let split = removable(in: url, path: path, category: category, cutoff: cutoff)
            if split.complete && !category.leadsToKept(path) {
                use = diskUse(of: [url])
            } else {
                parts = split.parts
                use = diskUse(of: parts)
                let kept = category.kept
                let notes = split.keptHits.sorted().map { kept[$0].note }
                note = notes.isEmpty ? (cutoff == nil ? nil : "Only logs more than a week old") : notes.joined(separator: ". ")
            }
        }
        // Not the bytes it gives back: a copy in the Trash that shares its blocks still belongs in the list.
        guard use.allocated > 0 else { return nil }

        let caution = category.caution(forFolder: folder).map(Caution.note)
            ?? AppUsage.app(using: name, in: category, running: running).map(Caution.inUse)
        return CleanupItem(url: url, category: category, size: use.freed, parts: parts, note: note, caution: caution)
    }

    private static let walkKeys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]

    /// What inside the folder may go: everything except kept work and, with a cutoff, files newer than
    /// it. `complete` says whether that is everything in it. A folder that leads to kept work is never
    /// taken whole, so work that appears in it after the scan is still safe. A folder that can't be
    /// read is left alone.
    private static func removable(
        in url: URL, path: [String], category: JunkCategory, cutoff: Date?
    ) -> (complete: Bool, parts: [URL], keptHits: Set<Int>) {
        guard let children = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: walkKeys) else {
            return (false, [], [])
        }
        var complete = true
        var parts: [URL] = []
        var hits: Set<Int> = []

        for child in children {
            let childPath = path + [child.lastPathComponent]
            if let hit = category.keptPattern(matching: childPath) {
                hits.insert(hit)
                complete = false
                continue
            }
            let values = try? child.resourceValues(forKeys: Set(walkKeys))
            let isFolder = values?.isDirectory == true && values?.isSymbolicLink != true
            let leads = category.leadsToKept(childPath)

            if isFolder && (leads || cutoff != nil) {
                let sub = removable(in: child, path: childPath, category: category, cutoff: cutoff)
                hits.formUnion(sub.keptHits)
                if sub.complete && !leads {
                    parts.append(child)
                } else {
                    parts += sub.parts
                    if !sub.complete { complete = false }
                }
            } else if let cutoff, !isFolder, (values?.contentModificationDate ?? .distantPast) > cutoff {
                complete = false
            } else {
                parts.append(child)
            }
        }
        return (complete, parts, hits)
    }

    /// Bytes the file, or everything under the folder, takes on disk. Unreadable parts count as zero.
    public static func allocatedSize(of url: URL) -> Int64 { diskUse(of: [url]).allocated }

    /// Bytes that deleting the file, or everything under the folder, gives back.
    public static func freedSize(of url: URL) -> Int64 { diskUse(of: [url]).freed }

    struct DiskUse {
        var allocated: Int64 = 0
        /// Leaves out what stays on disk because another file uses it too: the blocks of APFS copies,
        /// and files with a hard link somewhere else.
        var freed: Int64 = 0
    }

    static func diskUse(of urls: [URL]) -> DiskUse {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .linkCountKey, .mayShareFileContentKey,
        ]
        var use = DiskUse()
        /// Hard-linked files by their number on the disk: their size, and how many links are not seen yet.
        var linked: [UInt64: (size: Int64, missing: Int)] = [:]

        func add(_ file: URL, _ values: URLResourceValues?) {
            guard let values, values.isRegularFile == true else { return }
            let allocated = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            use.allocated += allocated
            let freed = values.mayShareFileContent == true ? min(privateSize(of: file) ?? allocated, allocated) : allocated
            if let links = values.linkCount, links > 1,
               let number = try? file.resourceValues(forKeys: [.fileIdentifierKey]).fileIdentifier {
                linked[number, default: (freed, links)].missing -= 1
            } else {
                use.freed += freed
            }
        }

        for url in urls {
            let own = try? url.resourceValues(forKeys: Set(keys))
            if own?.isRegularFile == true {
                add(url, own)
                continue
            }
            guard let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: keys,
                options: [],
                errorHandler: { _, _ in true }
            ) else { continue }
            for case let file as URL in enumerator {
                add(file, try? file.resourceValues(forKeys: Set(keys)))
            }
        }
        // A linked file only goes when every one of its links does.
        use.freed += linked.values.reduce(0) { $0 + ($1.missing <= 0 ? $1.size : 0) }
        return use
    }

    /// The bytes of a file that no APFS copy of it shares. Nil when the disk can't tell.
    private static func privateSize(of url: URL) -> Int64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // The answer: its own length in four bytes, then the size in eight.
        var answer = [UInt8](repeating: 0, count: 12)
        let options = UInt32(FSOPT_ATTR_CMN_EXTENDED) | UInt32(FSOPT_NOFOLLOW)
        guard getattrlist(url.path, &request, &answer, answer.count, options) == 0 else { return nil }
        return answer.withUnsafeBytes { bytes in
            guard bytes.loadUnaligned(as: UInt32.self) == 12 else { return nil }
            return bytes.loadUnaligned(fromByteOffset: 4, as: Int64.self)
        }
    }
}

extension JunkCategory {
    /// The kept patterns split into names.
    var keptPaths: [[String]] {
        kept.map { $0.pattern.split(separator: "/").map(String.init) }
    }

    /// The index of the kept pattern that `path`, its names from the category folder down, is.
    func keptPattern(matching path: [String]) -> Int? {
        keptPaths.firstIndex { $0.count == path.count && Self.matches($0, path) }
    }

    /// Whether kept work may lie inside `path`.
    func leadsToKept(_ path: [String]) -> Bool {
        keptPaths.contains { $0.count > path.count && Self.matches(Array($0.prefix(path.count)), path) }
    }

    private static func matches(_ pattern: [String], _ path: [String]) -> Bool {
        zip(pattern, path).allSatisfy { $0 == "*" || $0 == $1 }
    }
}
