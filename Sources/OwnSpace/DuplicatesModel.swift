import Foundation
import Observation
import OwnSpaceOrganizer

@MainActor @Observable
final class DuplicatesModel {
    enum SizeFloor: Int64, CaseIterable, Identifiable {
        case any = 1, kb100 = 100_000, mb1 = 1_000_000, mb10 = 10_000_000

        var id: Int64 { rawValue }
        var title: String { self == .any ? "Any size" : "\(rawValue.bytes) and up" }
    }

    var folders: [URL] = []
    var sizeFloor: SizeFloor = .any
    var mediaOnly = false
    var keepRule: KeepRule = .oldest { didSet { chooseKeepers() } }
    /// Copies inside this folder are kept first, such as the ones on a backup drive.
    var preferredFolder: URL? { didSet { chooseKeepers() } }
    var action: DuplicateAction = .moveToFolder
    var customDestination: URL?

    private(set) var groups: [DuplicateGroup] = []
    /// Group ID to the path of the copy that stays.
    private(set) var keepers: [String: String] = [:]
    private(set) var skipped: Set<String> = []
    private(set) var scannedFolders: [URL] = []
    private(set) var filesScanned = 0
    private(set) var isScanning = false
    private(set) var hasScanned = false
    /// Every group found was dealt with, so an empty list doesn't mean nothing was found.
    private(set) var allHandled = false
    private(set) var progressText = ""
    private(set) var progressValue: Double?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var scanID = UUID()

    var folderProblem: String? {
        for folder in folders {
            if let problem = FolderSafety.problem(with: folder, allowingHome: true) {
                return "\(folder.lastPathComponent): \(problem)"
            }
        }
        return nil
    }

    var canScan: Bool { !folders.isEmpty && folderProblem == nil && !isScanning }
    var activeGroups: [DuplicateGroup] { groups.filter { !skipped.contains($0.id) } }
    var extraCount: Int { activeGroups.reduce(0) { $0 + $1.extraCopies } }
    var reclaimable: Int64 { activeGroups.reduce(0) { $0 + $1.wastedBytes } }

    /// `_Duplicates` in the first folder scanned, unless another folder was chosen.
    var destination: URL? {
        customDestination ?? (scannedFolders.first ?? folders.first)?
            .appending(path: DuplicatePlanner.folderName, directoryHint: .isDirectory)
    }

    func add(_ urls: [URL]) {
        for url in urls where url.isFolder {
            let path = FolderScanner.canonicalPath(url)
            if !folders.contains(where: { FolderScanner.canonicalPath($0) == path }) { folders.append(url) }
        }
    }

    func remove(_ folder: URL) {
        folders.removeAll { $0 == folder }
        if preferredFolder == folder { preferredFolder = nil }
    }

    func isKept(_ file: ScannedFile, in group: DuplicateGroup) -> Bool { keepers[group.id] == file.url.path }
    func keep(_ file: ScannedFile, in group: DuplicateGroup) { keepers[group.id] = file.url.path }
    func isIncluded(_ group: DuplicateGroup) -> Bool { !skipped.contains(group.id) }

    func setIncluded(_ included: Bool, _ group: DuplicateGroup) {
        if included { skipped.remove(group.id) } else { skipped.insert(group.id) }
    }

    func includeAll(_ included: Bool) {
        skipped = included ? [] : Set(groups.map(\.id))
    }

    func scan() {
        guard canScan else { return }
        let roots = folders.map(FolderScanner.canonicalURL)
        var options = ScanOptions(minimumSize: sizeFloor.rawValue, skippedFolderNames: [DuplicatePlanner.folderName])
        if let customDestination { options.excludedFolders = [customDestination] }
        if mediaOnly { options.extensions = FileKinds.mediaExtensions }

        let id = UUID()
        scanID = id
        scanTask?.cancel()
        isScanning = true
        hasScanned = false
        allHandled = false
        groups = []
        keepers = [:]
        skipped = []
        progressText = "Listing files…"
        progressValue = nil

        scanTask = Task.detached(priority: .userInitiated) {
            do {
                let files = try FolderScanner.scan(roots, options: options) { count in
                    Task { @MainActor in self.report(id, "Listing files… \(count.formatted()) so far", nil) }
                }
                let found = try await DuplicateFinder.findDuplicates(in: files) { progress in
                    let text = "\(progress.phase.title)… \(progress.done.formatted()) of \(progress.total.formatted())"
                    Task { @MainActor in self.report(id, text, progress.fraction) }
                }
                await self.finish(id, groups: found, roots: roots, fileCount: files.count)
            } catch {
                await self.finish(id, groups: nil, roots: roots, fileCount: 0)
            }
        }
    }

    func stop() {
        scanTask?.cancel()
        scanID = UUID()
        isScanning = false
        progressText = ""
    }

    func plan() -> [PlannedOperation] {
        DuplicatePlanner.plan(activeGroups, keepers: keepers, roots: scannedFolders, action: action, destination: destination)
    }

    /// Drops the copies that were moved or removed, and the groups left with a single file.
    func applied(_ report: ExecutionReport) {
        let gone = Set(report.entry.operations.map(\.source))
        groups = groups.compactMap { group in
            let left = group.files.filter { !gone.contains($0.url.path) }
            return left.count > 1 ? DuplicateGroup(id: group.id, size: group.size, files: left) : nil
        }
        allHandled = groups.isEmpty
    }

    /// Files changed elsewhere, such as by Undo: what was found may no longer be true.
    func invalidate() {
        stop()
        groups = []
        keepers = [:]
        skipped = []
        hasScanned = false
        allHandled = false
    }

    private func report(_ id: UUID, _ text: String, _ value: Double?) {
        guard id == scanID, isScanning else { return }
        progressText = text
        progressValue = value
    }

    private func finish(_ id: UUID, groups found: [DuplicateGroup]?, roots: [URL], fileCount: Int) {
        guard id == scanID else { return }
        isScanning = false
        progressText = ""
        guard let found else { return }
        groups = found
        scannedFolders = roots
        filesScanned = fileCount
        hasScanned = true
        chooseKeepers()
    }

    private func chooseKeepers() {
        let preferred = preferredFolder.map(FolderScanner.canonicalPath)
        keepers = Dictionary(
            groups.map { ($0.id, keepRule.keeper(in: $0.files, preferringPath: preferred)?.url.path ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
    }
}
