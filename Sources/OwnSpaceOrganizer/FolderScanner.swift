import Foundation

/// A regular file found in a folder the user picked.
public struct ScannedFile: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let size: Int64
    public let created: Date?
    public let modified: Date?
    /// The drive it is on, such as "Macintosh HD" or an external SSD's name.
    public let volume: String?

    public init(url: URL, size: Int64, created: Date? = nil, modified: Date? = nil, volume: String? = nil) {
        self.url = url
        self.size = size
        self.created = created
        self.modified = modified
        self.volume = volume
    }

    public var name: String { url.lastPathComponent }

    /// The earliest date the file system knows. Copying a file resets its creation date but usually
    /// keeps its modification date, so the earlier of the two is closer to the truth.
    public var earliestDate: Date? { [created, modified].compactMap { $0 }.min() }
}

public struct ScanOptions: Sendable {
    public var recursive = true
    /// Lowercased extensions to keep; nil keeps every file.
    public var extensions: Set<String>?
    public var minimumSize: Int64 = 1
    /// Folder names never entered, such as the `_Duplicates` folder extra copies are moved into.
    public var skippedFolderNames: Set<String> = []
    public var excludedFolders: [URL] = []

    public init(
        recursive: Bool = true,
        extensions: Set<String>? = nil,
        minimumSize: Int64 = 1,
        skippedFolderNames: Set<String> = [],
        excludedFolders: [URL] = []
    ) {
        self.recursive = recursive
        self.extensions = extensions
        self.minimumSize = minimumSize
        self.skippedFolderNames = skippedFolderNames
        self.excludedFolders = excludedFolders
    }
}

public enum FolderScanner {
    /// Folders that tools manage themselves: moving a file out of one breaks a project or a backup.
    public static let toolFolderNames: Set<String> = [
        "node_modules", "Pods", "DerivedData", ".build", "__pycache__", "venv", ".venv", "Backups.backupdb",
    ]

    /// Lists the regular files in `roots`. Hidden files, app bundles and other packages (such as the
    /// Photos library), code projects and folders macOS manages are left out. A file reachable from
    /// two roots is listed once. Throws `CancellationError` when the surrounding task is cancelled.
    public static func scan(
        _ roots: [URL],
        options: ScanOptions = ScanOptions(),
        onProgress: (@Sendable (Int) -> Void)? = nil
    ) throws -> [ScannedFile] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey,
        ]
        let keySet = Set(keys)
        let excluded = Set(options.excludedFolders.map(canonicalPath))
        let protected = FolderSafety.protectedPaths(home: FileManager.default.homeDirectoryForCurrentUser)
        var enumerationOptions: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if !options.recursive { enumerationOptions.insert(.skipsSubdirectoryDescendants) }

        var seen = Set<String>()
        var files: [ScannedFile] = []

        for root in roots.map(canonicalURL) {
            let volume = try? root.resourceValues(forKeys: [.volumeNameKey]).volumeName
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: enumerationOptions,
                errorHandler: { _, _ in true }
            ) else { continue }

            for case let url as URL in enumerator {
                if Task.isCancelled { throw CancellationError() }
                guard let values = try? url.resourceValues(forKeys: keySet) else { continue }
                if values.isDirectory == true {
                    if skipsFolder(url, options: options, excluded: excluded, protected: protected) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                // Symbolic links are not regular files, so they are left out here too.
                guard values.isRegularFile == true else { continue }
                let size = Int64(values.fileSize ?? 0)
                guard size >= options.minimumSize else { continue }
                if let extensions = options.extensions, !extensions.contains(url.pathExtension.lowercased()) { continue }
                guard seen.insert(url.path).inserted else { continue }
                files.append(ScannedFile(
                    url: url, size: size, created: values.creationDate,
                    modified: values.contentModificationDate, volume: volume
                ))
                if let onProgress, files.count % 500 == 0 { onProgress(files.count) }
            }
        }
        return files
    }

    static func skipsFolder(_ url: URL, options: ScanOptions, excluded: Set<String>, protected: [String]) -> Bool {
        let name = url.lastPathComponent
        if toolFolderNames.contains(name) || options.skippedFolderNames.contains(name) { return true }
        if excluded.contains(url.path) || FolderSafety.isProtected(url.path, in: protected) { return true }
        // A git checkout: moving its files would break the project.
        return FileManager.default.fileExists(atPath: url.appending(path: ".git").path)
    }

    /// The URL with `..` and symbolic links resolved, so paths from different sources compare equal.
    /// Parts that do not exist yet, like a folder about to be created, are kept as they are.
    ///
    /// Uses realpath rather than `resolvingSymlinksInPath`, which turns /private/var back into /var
    /// while the file system's own listings say /private/var, so the two would never match.
    public static func canonicalURL(_ url: URL) -> URL {
        var existing = url.standardizedFileURL
        var missing: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.path != "/" {
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var result = existing
        if let resolved = realpath(existing.path, nil) {
            result = URL(filePath: String(cString: resolved), directoryHint: url.hasDirectoryPath ? .isDirectory : .inferFromPath)
            free(resolved)
        }
        for part in missing { result.append(path: part) }
        return result
    }

    public static func canonicalPath(_ url: URL) -> String { canonicalURL(url).path }
}

/// Keeps organizing away from folders macOS and apps manage.
public enum FolderSafety {
    private static let systemFolders = ["/System", "/Library", "/Applications", "/usr", "/bin", "/sbin", "/opt", "/cores"]
    /// Under the home folder. The Music and TV folders hold app libraries whose files must stay put.
    private static let homeFolders = ["Library", "Applications", ".Trash", "Music/Music", "Music/iTunes", "Movies/TV"]

    static func protectedPaths(home: URL) -> [String] {
        systemFolders + homeFolders.map { FolderScanner.canonicalPath(home.appending(path: $0)) }
    }

    public static func isProtected(_ path: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        isProtected(path, in: protectedPaths(home: home))
    }

    static func isProtected(_ path: String, in protected: [String]) -> Bool {
        protected.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// Why a folder can't be used, or nil when it can. Finding duplicates may cover the whole home
    /// folder; organizing it would scatter everything in it, so that needs a folder inside it.
    public static func problem(
        with folder: URL,
        allowingHome: Bool,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        let path = FolderScanner.canonicalPath(folder)
        if path == "/" { return "The whole disk is too broad. Pick a folder, such as Pictures or Downloads." }
        if !allowingHome, path == FolderScanner.canonicalPath(home) {
            return "Your whole home folder is too broad. Pick a folder inside it, such as Pictures or Downloads."
        }
        if isProtected(path, home: home) { return "macOS or an app manages this folder. Moving its files could break it." }
        if isInsidePackage(URL(filePath: path)) {
            return "This is part of an app or a library, such as the Photos library. Moving its files would break it."
        }
        return nil
    }

    /// True for a package, such as an app or the Photos library, and for any folder inside one.
    /// The open panel won't pick one, but a folder dragged in from Finder can be.
    public static func isInsidePackage(_ url: URL) -> Bool {
        var current = url
        while current.path != "/" && !current.path.isEmpty {
            if (try? current.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return true }
            current.deleteLastPathComponent()
        }
        return false
    }
}
