import Foundation
import Observation
import OwnSpaceOrganizer

/// Files photos, or any files, by where they came from: the phone that took them, an app such as
/// WhatsApp, AirDrop or a download.
@MainActor @Observable
final class SourcesModel {
    enum Scope: String, CaseIterable, Identifiable {
        case media, all
        var id: String { rawValue }
        var title: String { self == .media ? "Photos and videos" : "All files" }
    }

    /// A source found in the folder, and how many files came from it.
    struct Found: Identifiable {
        let source: FileSource
        let count: Int
        var id: String { source.folderName }
    }

    // Changing what is read starts over; changing how it is filed only redraws the plan.
    var folder: URL? { didSet { if folder != oldValue { reset() } } }
    var includeSubfolders = true { didSet { reset() } }
    var scope: Scope = .media { didSet { if scope != oldValue { reset() } } }
    var customDestination: URL? { didSet { if customDestination != oldValue { reset() } } }
    /// Folder names of the sources whose files stay where they are. Files that say nothing about
    /// where they came from stay unless asked, so a folder isn't emptied into "Unknown Source".
    var excluded: Set<String> = [FileSource.unknownFolder] { didSet { rebuildPlan() } }
    var videosSeparately = false { didSet { rebuildPlan() } }
    var kind: FileOperationKind = .move { didSet { rebuildPlan() } }

    let scanner = BackgroundScan()
    private(set) var items: [MediaInfo] = []
    private(set) var found: [Found] = []
    private(set) var plan: [PlannedOperation] = []
    private(set) var planGroups: [PlanGroup] = []
    private(set) var hasScanned = false
    @ObservationIgnored private var target: URL?
    @ObservationIgnored private var existing: [ScannedFile] = []

    var destination: URL? { customDestination ?? folder }

    var folderProblem: String? {
        if let folder, let problem = FolderSafety.problem(with: folder, allowingHome: false) { return problem }
        if let customDestination, let problem = FolderSafety.problem(with: customDestination, allowingHome: false) {
            return "Destination: \(problem)"
        }
        return nil
    }

    var canScan: Bool { folder != nil && folderProblem == nil && !scanner.isRunning }

    func isIncluded(_ found: Found) -> Bool { !excluded.contains(found.id) }

    func setIncluded(_ on: Bool, _ found: Found) {
        if on { excluded.remove(found.id) } else { excluded.insert(found.id) }
    }

    func scan() {
        guard canScan, let folder, let destination else { return }
        let root = FolderScanner.canonicalURL(folder)
        let target = FolderScanner.canonicalURL(destination)
        let extensions = scope == .media ? FileKinds.mediaExtensions : nil
        let options = ScanOptions(recursive: includeSubfolders, extensions: extensions)
        let sameFolder = target == root && includeSubfolders
        items = []
        found = []
        plan = []
        planGroups = []
        hasScanned = false

        scanner.start("Listing files…") { report in
            let files = try FolderScanner.scan([root], options: options) { count in
                report("Listing files… \(count.formatted()) so far", nil)
            }
            let items = try await MediaMetadataReader.read(files) { done, total in
                report("Reading where files came from… \(done.formatted()) of \(total.formatted())", Double(done) / Double(max(total, 1)))
            }
            // The source folders, and Videos for when videos go apart, so that copies made before
            // aren't made again. Not the whole destination, which may be large.
            let names = Set(items.map(\.source.folderName)).union([OrganizePlanner.videosFolder])
            let folders = names.map { target.appending(path: $0, directoryHint: .isDirectory) }.filter { $0.isFolder }
            let existing = try sameFolder ? files : FolderScanner.scan(folders, options: ScanOptions(extensions: extensions))
            return (items, existing)
        } done: { result in
            self.target = target
            self.items = result.0
            self.existing = result.1
            self.found = Dictionary(grouping: result.0, by: \.source)
                .map { Found(source: $0.key, count: $0.value.count) }
                .sorted { a, b in
                    // Unknown last, the rest from the most files to the fewest.
                    if (a.source == .unknown) != (b.source == .unknown) { return b.source == .unknown }
                    return a.count != b.count ? a.count > b.count : a.id.localizedStandardCompare(b.id) == .orderedAscending
                }
            self.hasScanned = true
            self.rebuildPlan()
        }
    }

    func stop() { scanner.stop() }

    /// Files have moved, so what was read no longer matches the disk: read the folder again.
    func applied(_ report: ExecutionReport) { scan() }

    /// Files changed elsewhere, such as by Undo: read the folder again before planning.
    func invalidate() { reset() }

    private func reset() {
        scanner.stop()
        items = []
        found = []
        plan = []
        planGroups = []
        existing = []
        hasScanned = false
    }

    private func rebuildPlan() {
        guard let target, hasScanned else { return }
        let chosen = items.filter { !excluded.contains($0.source.folderName) }
        let operations = OrganizePlanner.bySource(chosen, into: target, videosSeparately: videosSeparately, kind: kind)
        plan = OrganizePlanner.droppingCopiesAlreadyMade(operations, existing: existing)
        planGroups = PlanGroup.make(plan)
    }
}
