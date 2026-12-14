import Foundation

/// How dated folders are named.
public enum DateFolderStyle: String, CaseIterable, Identifiable, Sendable {
    case yearMonth, yearMonthDay, year, month, day

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .yearMonth: "2024 › 03 March"
        case .yearMonthDay: "2024 › 03 March › 2024-03-15"
        case .year: "2024"
        case .month: "2024-03"
        case .day: "2024-03-15"
        }
    }

    /// Month names in the Mac's language, for folders such as "03 March".
    public static let monthNames: [String] = DateFormatter().standaloneMonthSymbols

    public func folders(for date: Date, calendar: Calendar = .current) -> [String] {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let month = parts.month ?? 1
        let y = String(format: "%04d", parts.year ?? 0)
        let m = String(format: "%02d", month)
        let d = String(format: "%02d", parts.day ?? 1)
        let monthFolder = "\(m) \(Self.monthNames[(month - 1) % 12])"
        switch self {
        case .yearMonth: return [y, monthFolder]
        case .yearMonthDay: return [y, monthFolder, "\(y)-\(m)-\(d)"]
        case .year: return [y]
        case .month: return ["\(y)-\(m)"]
        case .day: return ["\(y)-\(m)-\(d)"]
        }
    }
}

/// A person seen in a photo, and how much of the photo their face fills.
public struct PersonInPhoto: Sendable {
    public let name: String
    public let prominence: Float

    public init(name: String, prominence: Float) {
        self.name = name
        self.prominence = prominence
    }
}

public struct PhotoPeople: Sendable {
    public let file: ScannedFile
    public let people: [PersonInPhoto]

    public init(file: ScannedFile, people: [PersonInPhoto]) {
        self.file = file
        self.people = people
    }
}

/// Turns what was found into file operations. Nothing here touches the disk; a file already in its
/// target folder gets no operation, so organizing a folder twice changes nothing the second time.
public enum OrganizePlanner {
    public static let unknownDateFolder = "Unknown Date"
    public static let unknownCameraFolder = "Unknown Camera"
    public static let videosFolder = "Videos"

    public static func byDate(
        _ items: [MediaInfo],
        into root: URL,
        style: DateFolderStyle,
        fallbackToFileDate: Bool,
        videosSeparately: Bool,
        kind: FileOperationKind
    ) -> [PlannedOperation] {
        let root = FolderScanner.canonicalURL(root)
        return items.compactMap { item in
            let date = item.captureDate ?? (fallbackToFileDate ? item.file.earliestDate : nil)
            var folders = date.map { style.folders(for: $0) } ?? [unknownDateFolder]
            if videosSeparately, item.kind == .video { folders.insert(videosFolder, at: 0) }
            return operation(item.file, root: root, folders: folders, kind: kind)
        }
    }

    public static func byCamera(
        _ items: [MediaInfo],
        into root: URL,
        videosSeparately: Bool,
        kind: FileOperationKind
    ) -> [PlannedOperation] {
        let root = FolderScanner.canonicalURL(root)
        return items.compactMap { item in
            var folders = [folderName(item.camera ?? unknownCameraFolder)]
            if videosSeparately, item.kind == .video { folders.insert(videosFolder, at: 0) }
            return operation(item.file, root: root, folders: folders, kind: kind)
        }
    }

    /// A folder for each phone or camera, each app such as WhatsApp or Facebook, Screenshots,
    /// AirDrop and Downloaded. Works for any file, not only photos.
    public static func bySource(
        _ items: [MediaInfo],
        into root: URL,
        videosSeparately: Bool,
        kind: FileOperationKind
    ) -> [PlannedOperation] {
        let root = FolderScanner.canonicalURL(root)
        return items.compactMap { item in
            var folders = [item.source.folderName]
            if videosSeparately, item.kind == .video { folders.insert(videosFolder, at: 0) }
            return operation(item.file, root: root, folders: folders, kind: kind)
        }
    }

    public static func byType(_ files: [ScannedFile], into root: URL, kind: FileOperationKind) -> [PlannedOperation] {
        let root = FolderScanner.canonicalURL(root)
        return files.compactMap { operation($0, root: root, folders: [FileCategory.of($0.url).rawValue], kind: kind) }
    }

    /// Each photo goes to the folder of the person whose face is largest in it. With
    /// `copyToEveryPerson`, the others get a copy, and the copies come first so that a move
    /// still finds the photo where it was.
    public static func byPeople(
        _ photos: [PhotoPeople],
        into root: URL,
        kind: FileOperationKind,
        copyToEveryPerson: Bool
    ) -> [PlannedOperation] {
        let root = FolderScanner.canonicalURL(root)
        var operations: [PlannedOperation] = []
        for photo in photos.sorted(by: { $0.file.url.path < $1.file.url.path }) {
            var largest: [String: Float] = [:]
            for person in photo.people {
                let name = folderName(person.name)
                largest[name] = max(largest[name] ?? 0, person.prominence)
            }
            let names = largest.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
            guard let main = names.first else { continue }
            if copyToEveryPerson {
                for name in names.dropFirst() {
                    if let copy = operation(photo.file, root: root, folders: [name], kind: .copy) { operations.append(copy) }
                }
            }
            if let primary = operation(photo.file, root: root, folders: [main], kind: kind) { operations.append(primary) }
        }
        return operations
    }

    /// Leaves out copies whose destination already holds a file of the same size, as after an
    /// earlier run with Copy, so running again doesn't make "photo (2).jpg" next to each one.
    /// `existing` is a scan of the destination folder.
    public static func droppingCopiesAlreadyMade(_ operations: [PlannedOperation], existing: [ScannedFile]) -> [PlannedOperation] {
        guard !existing.isEmpty else { return operations }
        let present = Set(existing.map { "\($0.size)|\($0.url.path)" })
        return operations.filter { $0.kind != .copy || !present.contains("\($0.size)|\($0.destination.path)") }
    }

    /// `root` must already be canonical, as the planners make it. Scanned files are too, so their
    /// paths compare directly, without resolving each one again.
    static func operation(_ file: ScannedFile, root: URL, folders: [String], kind: FileOperationKind) -> PlannedOperation? {
        var folder = root
        for name in folders { folder.append(path: name, directoryHint: .isDirectory) }
        if folder.path == file.url.deletingLastPathComponent().path { return nil }
        return PlannedOperation(
            source: file.url,
            destination: folder.appending(path: file.url.lastPathComponent),
            kind: kind,
            group: folders.joined(separator: " / "),
            size: file.size
        )
    }

    /// A name that is safe as a single folder: no slashes or colons, no leading dot, not empty.
    public static func folderName(_ name: String) -> String {
        let cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            .drop(while: { $0 == "." })
        return cleaned.isEmpty ? "Unnamed" : String(cleaned.prefix(120))
    }
}
