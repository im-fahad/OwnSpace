import Foundation
import Observation
import OwnSpaceOrganizer

/// Faces that look like the same person.
struct PersonGroup: Identifiable, Sendable {
    let id: UUID
    /// Clearest first, so the first one makes the best cover.
    var faces: [DetectedFace]
    /// Empty until the person is named.
    var name: String
    var number = 0

    var cover: DetectedFace { faces[0] }
    var title: String { name.isEmpty ? "Person \(number)" : name }
    var photoCount: Int { Set(faces.map(\.photo)).count }
}

@MainActor @Observable
final class PeopleModel {
    var source: URL? { didSet { if source != oldValue { reset() } } }
    var includeSubfolders = true { didSet { reset() } }
    var customDestination: URL? { didSet { if customDestination != oldValue { reset() } } }
    /// From 0 (join more faces into one person) to 1 (split more readily).
    var strictness = 0.5 { didSet { scheduleRegroup() } }
    var showSingles = false { didSet { rebuildPlan() } }
    var onlyNamed = true { didSet { rebuildPlan() } }
    var copyToEveryPerson = true { didSet { rebuildPlan() } }
    var kind: FileOperationKind = .copy { didSet { rebuildPlan() } }

    let scanner = BackgroundScan()
    private(set) var groups: [PersonGroup] = []
    private(set) var faceCount = 0
    private(set) var photosScanned = 0
    private(set) var isGrouping = false
    private(set) var hasScanned = false
    private(set) var removedFaces: Set<UUID> = []
    private(set) var plan: [PlannedOperation] = []
    private(set) var planGroups: [PlanGroup] = []

    @ObservationIgnored private var faces: [DetectedFace] = []
    @ObservationIgnored private var vectors: [[Float]] = []
    @ObservationIgnored private var faceNames: [UUID: String] = [:]
    /// Scanned photos by path.
    @ObservationIgnored private var photos: [String: ScannedFile] = [:]
    @ObservationIgnored private var existing: [ScannedFile] = []
    @ObservationIgnored private var target: URL?
    @ObservationIgnored private var regroupTask: Task<Void, Never>?

    static let folderName = "People"

    var destination: URL? { customDestination ?? source?.appending(path: Self.folderName, directoryHint: .isDirectory) }
    var threshold: Float { Float(0.25 + strictness * 0.5) }

    var folderProblem: String? {
        if let source, let problem = FolderSafety.problem(with: source, allowingHome: false) { return problem }
        if let customDestination, let problem = FolderSafety.problem(with: customDestination, allowingHome: false) {
            return "Destination: \(problem)"
        }
        return nil
    }

    var canScan: Bool { source != nil && folderProblem == nil && !scanner.isRunning }

    /// The people shown: everyone seen more than once, everyone named, and the rest on request.
    var shownGroups: [PersonGroup] {
        showSingles ? groups : groups.filter { $0.faces.count > 1 || !$0.name.isEmpty }
    }

    var namedCount: Int { groups.filter { !$0.name.isEmpty }.count }
    var photosInPlan: Int { Set(plan.map(\.source)).count }

    func group(_ id: PersonGroup.ID) -> PersonGroup? { groups.first { $0.id == id } }

    // MARK: Scanning

    func scan() {
        guard canScan, let source, let destination else { return }
        let root = FolderScanner.canonicalURL(source)
        let target = FolderScanner.canonicalURL(destination)
        let options = ScanOptions(recursive: includeSubfolders, extensions: FileKinds.imageExtensions, excludedFolders: [target])
        reset()

        scanner.start("Listing photos…") { report in
            let files = try FolderScanner.scan([root], options: options) { count in
                report("Listing photos… \(count.formatted()) so far", nil)
            }
            let faces = try await FaceAnalyzer.detectFaces(in: files) { done, total in
                report("Looking for faces… \(done.formatted()) of \(total.formatted()) photos", Double(done) / Double(max(total, 1)))
            }
            report("Comparing \(faces.count.counted("face"))…", nil)
            let vectors = FaceClustering.centered(faces.map(\.embedding))
            let existing = try target.isFolder ? FolderScanner.scan([target], options: ScanOptions(extensions: FileKinds.imageExtensions)) : []
            return Found(files: files, faces: faces, vectors: vectors, existing: existing)
        } done: { found in
            self.target = target
            self.faces = found.faces
            self.vectors = found.vectors
            self.existing = found.existing
            self.photos = Dictionary(found.files.map { ($0.url.path, $0) }, uniquingKeysWith: { first, _ in first })
            self.photosScanned = found.files.count
            self.faceCount = found.faces.count
            self.hasScanned = true
            self.regroup()
        }
    }

    private struct Found: Sendable {
        let files: [ScannedFile]
        let faces: [DetectedFace]
        let vectors: [[Float]]
        let existing: [ScannedFile]
    }

    func stop() { scanner.stop() }

    /// Keeps the names given: photos that moved leave the groups, and copies made count as there
    /// already, so running again files only what is new.
    func applied(_ report: ExecutionReport) {
        let operations = report.entry.operations
        existing += operations.filter { $0.kind == .copy }.compactMap { operation in
            photos[operation.source].map { ScannedFile(url: URL(filePath: operation.destination), size: $0.size) }
        }
        let moved = Set(operations.filter { $0.kind == .move }.map(\.source))
        if !moved.isEmpty {
            let keep = faces.indices.filter { !moved.contains(faces[$0].photo.path) }
            faces = keep.map { faces[$0] }
            vectors = keep.map { vectors[$0] }
            for path in moved { photos[path] = nil }
            for at in groups.indices { groups[at].faces.removeAll { moved.contains($0.photo.path) } }
            groups = Self.numbered(groups.filter { !$0.faces.isEmpty })
            faceCount = faces.count
            photosScanned = photos.count
        }
        rebuildPlan()
    }

    /// Files changed elsewhere, such as by Undo: read the folder again before planning.
    func invalidate() { reset() }

    private func reset() {
        scanner.stop()
        regroupTask?.cancel()
        isGrouping = false
        groups = []
        faces = []
        vectors = []
        faceNames = [:]
        photos = [:]
        existing = []
        removedFaces = []
        faceCount = 0
        photosScanned = 0
        plan = []
        planGroups = []
        hasScanned = false
    }

    // MARK: Grouping

    private func scheduleRegroup() {
        guard hasScanned else { return }
        regroupTask?.cancel()
        regroupTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { regroup() }
        }
    }

    /// Groups the faces again in the background, keeping the names already given.
    private func regroup() {
        regroupTask?.cancel()
        let faces = faces, vectors = vectors, names = faceNames, removed = removedFaces, threshold = threshold
        isGrouping = true
        regroupTask = Task {
            let made = await Task.detached(priority: .userInitiated) {
                Self.makeGroups(faces: faces, vectors: vectors, threshold: threshold, names: names, removed: removed)
            }.value
            guard !Task.isCancelled else { return }
            groups = made
            isGrouping = false
            rebuildPlan()
        }
    }

    nonisolated static func makeGroups(
        faces: [DetectedFace],
        vectors: [[Float]],
        threshold: Float,
        names: [UUID: String],
        removed: Set<UUID>
    ) -> [PersonGroup] {
        let kept = faces.indices.filter { !removed.contains(faces[$0].id) }
        let subset = kept.map { vectors[$0] }
        let seedOrder = subset.indices.sorted { faces[kept[$0]].quality > faces[kept[$1]].quality }
        let clusters = FaceClustering.cluster(subset, threshold: threshold, seedOrder: seedOrder)

        let made = clusters.map { cluster -> PersonGroup in
            let members = cluster.map { faces[kept[$0]] }.sorted { $0.quality > $1.quality }
            // A group takes a name given before when enough of its faces carry it, so one stray
            // face doesn't rename a stranger.
            var votes: [String: Int] = [:]
            for face in members { if let name = names[face.id] { votes[name, default: 0] += 1 } }
            let best = votes.max { ($0.value, $1.key) < ($1.value, $0.key) }
            let name = best.flatMap { $0.value * 3 >= members.count ? $0.key : nil } ?? ""
            return PersonGroup(id: UUID(), faces: members, name: name)
        }
        return numbered(mergedByName(made))
    }

    /// Groups given the same name are one person.
    nonisolated static func mergedByName(_ groups: [PersonGroup]) -> [PersonGroup] {
        var result: [PersonGroup] = []
        var index: [String: Int] = [:]
        for group in groups.sorted(by: { $0.faces.count > $1.faces.count }) {
            let key = group.name.lowercased()
            if !key.isEmpty, let at = index[key] {
                result[at].faces = (result[at].faces + group.faces).sorted { $0.quality > $1.quality }
            } else {
                if !key.isEmpty { index[key] = result.count }
                result.append(group)
            }
        }
        return result
    }

    /// Largest first, numbered in that order for "Person 1", "Person 2".
    nonisolated static func numbered(_ groups: [PersonGroup]) -> [PersonGroup] {
        groups.sorted { ($0.faces.count, $1.title) > ($1.faces.count, $0.title) }
            .enumerated()
            .map { offset, group in
                var group = group
                group.number = offset + 1
                return group
            }
    }

    // MARK: Correcting

    func rename(_ id: PersonGroup.ID, to newName: String) {
        guard let at = groups.firstIndex(where: { $0.id == id }) else { return }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != groups[at].name else { return }
        groups[at].name = name
        for face in groups[at].faces { faceNames[face.id] = name.isEmpty ? nil : name }
        groups = Self.numbered(Self.mergedByName(groups))
        rebuildPlan()
    }

    /// Takes a face out of a person, and out of filing, for faces grouped wrongly or not faces at all.
    func remove(_ face: DetectedFace) {
        removedFaces.insert(face.id)
        faceNames[face.id] = nil
        for at in groups.indices { groups[at].faces.removeAll { $0.id == face.id } }
        groups = Self.numbered(groups.filter { !$0.faces.isEmpty })
        rebuildPlan()
    }

    func move(_ face: DetectedFace, to id: PersonGroup.ID) {
        guard let to = groups.firstIndex(where: { $0.id == id }) else { return }
        for at in groups.indices { groups[at].faces.removeAll { $0.id == face.id } }
        groups[to].faces = (groups[to].faces + [face]).sorted { $0.quality > $1.quality }
        faceNames[face.id] = groups[to].name.isEmpty ? nil : groups[to].name
        groups = Self.numbered(groups.filter { !$0.faces.isEmpty })
        rebuildPlan()
    }

    /// Someone not worth a folder, such as a stranger in the background.
    func ignore(_ id: PersonGroup.ID) {
        guard let group = group(id) else { return }
        for face in group.faces {
            removedFaces.insert(face.id)
            faceNames[face.id] = nil
        }
        groups.removeAll { $0.id == id }
        groups = Self.numbered(groups)
        rebuildPlan()
    }

    func restoreRemoved() {
        removedFaces = []
        regroup()
    }

    // MARK: Planning

    private func rebuildPlan() {
        guard let target, hasScanned else { return }
        let filed = shownGroups.filter { !onlyNamed || !$0.name.isEmpty }
        var people: [String: [PersonInPhoto]] = [:]
        for group in filed {
            for face in group.faces {
                people[face.photo.path, default: []].append(PersonInPhoto(name: group.title, prominence: face.prominence))
            }
        }
        let photos = people.compactMap { path, people in self.photos[path].map { PhotoPeople(file: $0, people: people) } }
        let operations = OrganizePlanner.byPeople(photos, into: target, kind: kind, copyToEveryPerson: copyToEveryPerson)
        plan = OrganizePlanner.droppingCopiesAlreadyMade(operations, existing: existing)
        planGroups = PlanGroup.make(plan)
    }
}
