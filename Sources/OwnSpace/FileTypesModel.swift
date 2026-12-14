import Foundation
import Observation
import OwnSpaceOrganizer

@MainActor @Observable
final class FileTypesModel {
    var source: URL? { didSet { if source != oldValue { reset() } } }
    /// Off by default: a messy folder such as Downloads is usually loose files, and its subfolders
    /// are often things that belong together.
    var includeSubfolders = false { didSet { reset() } }
    var customDestination: URL? { didSet { if customDestination != oldValue { reset() } } }
    var enabled: Set<FileCategory> = Set(FileCategory.allCases) { didSet { rebuildPlan() } }
    var kind: FileOperationKind = .move { didSet { rebuildPlan() } }

    let scanner = BackgroundScan()
    private(set) var files: [ScannedFile] = []
    private(set) var counts: [FileCategory: Int] = [:]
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

    func isEnabled(_ category: FileCategory) -> Bool { enabled.contains(category) }

    func setEnabled(_ on: Bool, _ category: FileCategory) {
        if on { enabled.insert(category) } else { enabled.remove(category) }
    }

    func scan() {
        guard canScan, let source, let destination else { return }
        let root = FolderScanner.canonicalURL(source)
        let target = FolderScanner.canonicalURL(destination)
        let options = ScanOptions(recursive: includeSubfolders)
        let sameFolder = target == root && includeSubfolders
        files = []
        counts = [:]
        plan = []
        planGroups = []
        hasScanned = false

        scanner.start("Listing files…") { report in
            let files = try FolderScanner.scan([root], options: options) { count in
                report("Listing files… \(count.formatted()) so far", nil)
            }
            // The type folders themselves, so that copies made before aren't made again.
            let folders = FileCategory.allCases.map { target.appending(path: $0.rawValue, directoryHint: .isDirectory) }
            let existing = try sameFolder ? files : FolderScanner.scan(folders.filter { $0.isFolder })
            return (files, existing)
        } done: { result in
            self.target = target
            self.files = result.0
            self.existing = result.1
            self.counts = Dictionary(grouping: result.0, by: { FileCategory.of($0.url) }).mapValues(\.count)
            self.hasScanned = true
            self.rebuildPlan()
        }
    }

    func stop() { scanner.stop() }

    func applied(_ report: ExecutionReport) { scan() }

    /// Files changed elsewhere, such as by Undo: read the folder again before planning.
    func invalidate() { reset() }

    private func reset() {
        scanner.stop()
        files = []
        counts = [:]
        plan = []
        planGroups = []
        existing = []
        hasScanned = false
    }

    private func rebuildPlan() {
        guard let target, hasScanned else { return }
        let chosen = files.filter { enabled.contains(FileCategory.of($0.url)) }
        plan = OrganizePlanner.droppingCopiesAlreadyMade(OrganizePlanner.byType(chosen, into: target, kind: kind), existing: existing)
        planGroups = PlanGroup.make(plan)
    }
}
