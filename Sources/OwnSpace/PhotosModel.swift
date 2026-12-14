import Foundation
import Observation
import OwnSpaceOrganizer

@MainActor @Observable
final class PhotosModel {
    enum Grouping: String, CaseIterable, Identifiable {
        case date, camera
        var id: String { rawValue }
        var title: String { self == .date ? "Date" : "Camera" }
    }

    // Changing what is read starts over; changing how it is filed only redraws the plan.
    var source: URL? { didSet { if source != oldValue { reset() } } }
    var includeSubfolders = true { didSet { reset() } }
    /// Where the new folders go; the photo folder itself unless another is chosen.
    var customDestination: URL? { didSet { if customDestination != oldValue { reset() } } }
    var grouping: Grouping = .date { didSet { rebuildPlan() } }
    var style: DateFolderStyle = .yearMonth { didSet { rebuildPlan() } }
    var fallbackToFileDate = true { didSet { rebuildPlan() } }
    var includeVideos = true { didSet { rebuildPlan() } }
    var videosSeparately = false { didSet { rebuildPlan() } }
    var kind: FileOperationKind = .move { didSet { rebuildPlan() } }

    let scanner = BackgroundScan()
    private(set) var items: [MediaInfo] = []
    private(set) var plan: [PlannedOperation] = []
    private(set) var planGroups: [PlanGroup] = []
    private(set) var hasScanned = false
    @ObservationIgnored private var target: URL?
    @ObservationIgnored private var existing: [ScannedFile] = []

    var destination: URL? { customDestination ?? source }

    var folderProblem: String? {
        if let source, let problem = FolderSafety.problem(with: source, allowingHome: false) { return problem }
        if let customDestination, let problem = FolderSafety.problem(with: customDestination, allowingHome: false) {
            return "Destination: \(problem)"
        }
        return nil
    }

    var canScan: Bool { source != nil && folderProblem == nil && !scanner.isRunning }
    var withoutDate: Int { items.filter { $0.captureDate == nil }.count }
    var withoutCamera: Int { items.filter { $0.camera == nil }.count }
    var planSize: Int64 { plan.reduce(0) { $0 + $1.size } }

    func scan() {
        guard canScan, let source, let destination else { return }
        let root = FolderScanner.canonicalURL(source)
        let target = FolderScanner.canonicalURL(destination)
        let options = ScanOptions(recursive: includeSubfolders, extensions: FileKinds.mediaExtensions)
        let sameFolder = target == root && includeSubfolders
        items = []
        plan = []
        planGroups = []
        hasScanned = false

        scanner.start("Listing photos…") { report in
            let files = try FolderScanner.scan([root], options: options) { count in
                report("Listing photos… \(count.formatted()) so far", nil)
            }
            let items = try await MediaMetadataReader.read(files) { done, total in
                report("Reading dates and cameras… \(done.formatted()) of \(total.formatted())", Double(done) / Double(max(total, 1)))
            }
            let existing = try sameFolder ? files : FolderScanner.scan([target], options: ScanOptions(extensions: FileKinds.mediaExtensions))
            return (items, existing)
        } done: { result in
            self.target = target
            self.items = result.0
            self.existing = result.1
            self.hasScanned = true
            self.rebuildPlan()
        }
    }

    func stop() { scanner.stop() }

    /// Files have moved, so what was read no longer matches the disk: read the folder again.
    func applied(_ report: ExecutionReport) {
        scan()
    }

    /// Files changed elsewhere, such as by Undo: read the folder again before planning.
    func invalidate() { reset() }

    private func reset() {
        scanner.stop()
        items = []
        plan = []
        planGroups = []
        existing = []
        hasScanned = false
    }

    private func rebuildPlan() {
        guard let target, hasScanned else { return }
        let chosen = includeVideos ? items : items.filter { $0.kind != .video }
        let operations = switch grouping {
        case .date:
            OrganizePlanner.byDate(chosen, into: target, style: style, fallbackToFileDate: fallbackToFileDate, videosSeparately: videosSeparately, kind: kind)
        case .camera:
            OrganizePlanner.byCamera(chosen, into: target, videosSeparately: videosSeparately, kind: kind)
        }
        plan = OrganizePlanner.droppingCopiesAlreadyMade(operations, existing: existing)
        planGroups = PlanGroup.make(plan)
    }
}
