import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OwnSpaceOrganizer

private func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ownspace-organizer-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@discardableResult
private func write(_ data: Data, to url: URL) throws -> URL {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
    return url
}

@discardableResult
private func write(_ text: String, to url: URL) throws -> URL { try write(Data(text.utf8), to: url) }

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

/// A tiny JPEG carrying a capture date and camera in its EXIF data, and any other `properties`.
private func writePhoto(
    to url: URL, taken: String?, make: String? = nil, model: String? = nil, properties extra: [CFString: Any] = [:]
) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let context = try #require(CGContext(
        data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
    let image = try #require(context.makeImage())
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    var properties: [CFString: Any] = [:]
    if let taken { properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken] }
    if let make, let model { properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: make, kCGImagePropertyTIFFModel: model] }
    properties.merge(extra) { $1 }
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
}

// MARK: Scanning

@Test func scanSkipsHiddenFilesToolFoldersAndGitProjects() throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    try write("keep", to: root.appending(path: "photo.jpg"))
    try write("hidden", to: root.appending(path: ".secret"))
    try write("dep", to: root.appending(path: "web/node_modules/lib/index.js"))
    try write("repo", to: root.appending(path: "app/main.swift"))
    try write("git", to: root.appending(path: "app/.git/HEAD"))
    try write("moved", to: root.appending(path: "_Duplicates/old.jpg"))

    let files = try FolderScanner.scan([root], options: ScanOptions(skippedFolderNames: [DuplicatePlanner.folderName]))

    #expect(files.map(\.name) == ["photo.jpg"])
}

@Test func overlappingFoldersListEachFileOnce() throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    try write("only", to: root.appending(path: "sub/only.txt"))

    let files = try FolderScanner.scan([root, root.appending(path: "sub")])

    #expect(files.count == 1)
}

@Test func refusesFoldersMacOSManagesAndTooBroadOnes() {
    let home = FileManager.default.homeDirectoryForCurrentUser
    #expect(FolderSafety.problem(with: URL(filePath: "/"), allowingHome: true) != nil)
    #expect(FolderSafety.problem(with: URL(filePath: "/System/Library"), allowingHome: true) != nil)
    #expect(FolderSafety.problem(with: home.appending(path: "Library/Caches"), allowingHome: true) != nil)
    #expect(FolderSafety.problem(with: home, allowingHome: false) != nil)
    #expect(FolderSafety.problem(with: home, allowingHome: true) == nil)
    #expect(FolderSafety.problem(with: home.appending(path: "Pictures"), allowingHome: false) == nil)
}

@Test func refusesPackagesDraggedInSuchAsAppsAndLibraries() throws {
    let folder = try makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let inside = folder.appending(path: "Some.app/Contents/Resources")
    try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
    #expect(FolderSafety.problem(with: folder.appending(path: "Some.app"), allowingHome: false) != nil)
    #expect(FolderSafety.problem(with: inside, allowingHome: false) != nil)
    #expect(FolderSafety.problem(with: folder, allowingHome: false) == nil)
}

// MARK: Duplicates

@Test func findsCopiesByContentNotName() async throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    try write("hello world", to: root.appending(path: "a.txt"))
    try write("hello world", to: root.appending(path: "sub/copy of a.txt"))
    try write("hello wor1d", to: root.appending(path: "same size.txt"))
    let big = Data((0..<200_000).map { UInt8($0 % 251) })
    try write(big, to: root.appending(path: "big.bin"))
    try write(big, to: root.appending(path: "deep/er/big again.bin"))
    var tail = big
    tail[tail.count - 1] ^= 0xFF
    try write(tail, to: root.appending(path: "same start.bin"))

    let groups = try await DuplicateFinder.findDuplicates(in: try FolderScanner.scan([root]))

    #expect(groups.count == 2)
    #expect(groups[0].files.map(\.name).sorted() == ["big again.bin", "big.bin"])
    #expect(groups[0].wastedBytes == 200_000)
    #expect(groups[1].files.map(\.name).sorted() == ["a.txt", "copy of a.txt"])
}

@Test func keepRulePrefersAFolderThenAppliesTheRule() {
    let old = Date(timeIntervalSince1970: 1_000)
    let new = Date(timeIntervalSince1970: 2_000)
    let files = [
        ScannedFile(url: URL(filePath: "/Mac/Pictures/a.jpg"), size: 1, modified: old),
        ScannedFile(url: URL(filePath: "/Volumes/SSD/Backup/a.jpg"), size: 1, modified: new),
        ScannedFile(url: URL(filePath: "/Volumes/SSD/Backup/very/deep/a.jpg"), size: 1, modified: new),
    ]
    #expect(KeepRule.oldest.keeper(in: files)?.url.path == "/Mac/Pictures/a.jpg")
    #expect(KeepRule.newest.keeper(in: files)?.url.path == "/Volumes/SSD/Backup/a.jpg")
    #expect(KeepRule.oldest.keeper(in: files, preferringPath: "/Volumes/SSD")?.url.path == "/Volumes/SSD/Backup/a.jpg")
}

@Test func movingExtrasKeepsTheirFoldersAndUndoPutsThemBack() async throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let original = try write("same", to: root.appending(path: "photos/a.jpg"))
    let extra = try write("same", to: root.appending(path: "photos/old/a.jpg"))
    let groups = try await DuplicateFinder.findDuplicates(in: try FolderScanner.scan([root]))
    let group = try #require(groups.first)
    let keeper = try #require(group.files.first { !$0.url.path.contains("/old/") })
    let destination = root.appending(path: DuplicatePlanner.folderName)

    let plan = DuplicatePlanner.plan(
        groups, keepers: [group.id: keeper.url.path], roots: [root], action: .moveToFolder, destination: destination
    )
    #expect(plan.count == 1)
    #expect(plan[0].destination.path.hasSuffix("_Duplicates/\(root.lastPathComponent)/photos/old/a.jpg"))

    let report = FileOperationExecutor.execute(plan, title: "Duplicates")
    #expect(report.failures.isEmpty)
    #expect(!exists(extra))
    #expect(exists(original))
    #expect(exists(URL(filePath: report.entry.operations[0].destination)))

    let undo = FileOperationExecutor.undo(report.entry)
    #expect(undo.restored == 1)
    #expect(exists(extra))
    #expect(!exists(destination), "the folders it created are removed once empty")
}

@Test func deleteRemovesForGoodAndCannotBeUndone() throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = try write("bye", to: root.appending(path: "copy.txt"))

    let report = FileOperationExecutor.execute(
        [PlannedOperation(source: file, destination: file, kind: .delete, group: "", size: 3)], title: "Delete"
    )

    #expect(!exists(file))
    #expect(report.entry.count(.delete) == 1)
    #expect(!report.entry.canUndo)
}

@Test func aNameClashGetsANumberInsteadOfReplacing() throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    try write("already here", to: root.appending(path: "dest/a.txt"))
    let source = try write("new", to: root.appending(path: "a.txt"))

    let report = FileOperationExecutor.execute(
        [PlannedOperation(source: source, destination: root.appending(path: "dest/a.txt"), kind: .move, group: "dest", size: 3)],
        title: "Move"
    )

    #expect(report.failures.isEmpty)
    #expect(try String(contentsOf: root.appending(path: "dest/a.txt"), encoding: .utf8) == "already here")
    #expect(try String(contentsOf: root.appending(path: "dest/a (2).txt"), encoding: .utf8) == "new")
}

@Test func refusesToTouchProtectedFoldersWhateverThePlanSays() {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let inside = home.appending(path: "Library/Preferences/com.example.plist")
    let report = FileOperationExecutor.execute(
        [PlannedOperation(source: inside, destination: home.appending(path: "Desktop/x.plist"), kind: .move, group: "", size: 1)],
        title: "Bad plan"
    )
    #expect(report.entry.operations.isEmpty)
    #expect(report.failures.count == 1)
}

// MARK: Photos

@Test func readsTheDateAPhotoWasTakenAndItsCamera() async throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    try writePhoto(to: root.appending(path: "IMG_0001.jpg"), taken: "2021:07:04 10:30:00", make: "Apple", model: "iPhone 12")

    let file = try #require(try FolderScanner.scan([root]).first)
    let info = await MediaMetadataReader.read(file)

    let date = try #require(info.captureDate)
    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour], from: date)
    #expect(parts.year == 2021 && parts.month == 7 && parts.day == 4 && parts.hour == 10)
    #expect(info.camera == "Apple iPhone 12")
}

@Test func organizingByDateTwiceChangesNothingTheSecondTime() async throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    try writePhoto(to: root.appending(path: "a.jpg"), taken: "2021:07:04 10:30:00")
    try writePhoto(to: root.appending(path: "trip/b.jpg"), taken: "2019:12:31 23:59:00")
    try writePhoto(to: root.appending(path: "c.jpg"), taken: nil)

    func plan() async throws -> [PlannedOperation] {
        var infos: [MediaInfo] = []
        for file in try FolderScanner.scan([root]) { infos.append(await MediaMetadataReader.read(file)) }
        return OrganizePlanner.byDate(infos, into: root, style: .yearMonth, fallbackToFileDate: false, videosSeparately: false, kind: .move)
    }

    let first = try await plan()
    let july = DateFolderStyle.monthNames[6]
    #expect(Set(first.map(\.group)) == ["2021 / 07 \(july)", "2019 / 12 \(DateFolderStyle.monthNames[11])", "Unknown Date"])
    #expect(FileOperationExecutor.execute(first, title: "Date").failures.isEmpty)
    #expect(exists(root.appending(path: "2021/07 \(july)/a.jpg")))
    #expect(try await plan().isEmpty)
}

@Test func parsesExifDatesAndRejectsPlaceholders() {
    #expect(MediaMetadataReader.parseExifDate("2021:07:04 10:30:00") != nil)
    #expect(MediaMetadataReader.parseExifDate("2021:07:04 10:30:00.123+02:00") != nil)
    #expect(MediaMetadataReader.parseExifDate("0000:00:00 00:00:00") == nil)
    #expect(MediaMetadataReader.parseExifDate("") == nil)
}

@Test func namesCamerasWithoutRepeatingTheMaker() {
    #expect(MediaMetadataReader.cameraName(make: "Canon", model: "Canon EOS R5") == "Canon EOS R5")
    #expect(MediaMetadataReader.cameraName(make: "NIKON CORPORATION", model: "NIKON D750") == "NIKON D750")
    #expect(MediaMetadataReader.cameraName(make: "Apple", model: "iPhone 15 Pro") == "Apple iPhone 15 Pro")
    #expect(MediaMetadataReader.cameraName(make: nil, model: nil) == nil)
}

// MARK: Sources

/// Sets an extended attribute the way macOS does when a file arrives.
private func setAttribute(_ name: String, _ data: Data, on url: URL) {
    let result = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, data.count, 0, 0) }
    #expect(result == 0)
}

private func plist(_ value: Any) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
}

@Test func recognizesTheNamesAppsGiveTheirFiles() {
    let cases: [(String, FileSource)] = [
        ("IMG-20240315-WA0001.jpg", .app("WhatsApp")),
        ("VID-20240315-WA0012(1).mp4", .app("WhatsApp")),
        ("DOC-20240315-WA0003.pdf", .app("WhatsApp")),
        ("WhatsApp Image 2024-03-15 at 10.30.00.jpeg", .app("WhatsApp")),
        ("FB_IMG_1710495000000.jpg", .app("Facebook")),
        ("434343434_1234567890123456_7890123456789012345_n.jpg", .app("Facebook")),
        ("received_1234567890123456.jpeg", .app("Messenger")),
        ("photo_2024-03-15_10-30-00.jpg", .app("Telegram")),
        ("Snapchat-1234567890.jpg", .app("Snapchat")),
        ("signal-2024-03-15-103000.jpg", .app("Signal")),
        ("Screenshot 2024-03-15 at 10.30.00.png", .screenshot),
        ("Screenshot_20240315-103000.png", .screenshot),
        ("Screen Recording 2024-03-15 at 10.30.00.mov", .screenRecording),
        ("RPReplay_Final1710495000.MP4", .screenRecording),
        ("IMG_0001.JPG", .unknown),
        ("holiday.jpg", .unknown),
    ]
    for (name, expected) in cases {
        #expect(SourceDetector.source(of: SourceClues(fileName: name)) == expected, "\(name)")
    }
}

@Test func anAppBeatsTheCameraAndTheCameraBeatsHowItArrived() {
    // Sent over WhatsApp but kept the sender's camera: it came from WhatsApp.
    #expect(SourceDetector.source(of: SourceClues(fileName: "a.jpg", camera: "Samsung SM-S918B", quarantineAgent: "WhatsApp")) == .app("WhatsApp"))
    // AirDropped or downloaded from the user's own phone: the phone took it.
    #expect(SourceDetector.source(of: SourceClues(fileName: "a.jpg", camera: "Apple iPhone 15", quarantineAgent: "sharingd")) == .camera("Apple iPhone 15"))
    #expect(SourceDetector.source(of: SourceClues(fileName: "a.jpg", camera: "Apple iPhone 15", whereFroms: ["https://drive.example.com/x"])) == .camera("Apple iPhone 15"))
    // Without a camera, how it arrived decides.
    #expect(SourceDetector.source(of: SourceClues(fileName: "a.jpg", quarantineAgent: "sharingd")) == .airDrop)
    #expect(SourceDetector.source(of: SourceClues(fileName: "a.pdf", whereFroms: ["https://example.com/a.pdf", "https://example.com/"])) == .downloaded)
    #expect(SourceDetector.source(of: SourceClues(fileName: "a.zip", quarantineAgent: "Google Chrome")) == .downloaded)
    // A screenshot stays a screenshot, whatever else it carries.
    #expect(SourceDetector.source(of: SourceClues(fileName: "IMG_0002.PNG", camera: "Apple iPhone 15", userComment: "Screenshot")) == .screenshot)
}

@Test func theWebPageNamesTheSiteBeforeItsServers() {
    let instagram = SourceClues(fileName: "a.jpg", whereFroms: ["https://scontent.xx.fbcdn.net/v/a.jpg", "https://www.instagram.com/"])
    #expect(SourceDetector.source(of: instagram) == .app("Instagram"))
    let facebook = SourceClues(fileName: "a.jpg", whereFroms: ["https://scontent.xx.fbcdn.net/v/a.jpg"])
    #expect(SourceDetector.source(of: facebook) == .app("Facebook"))
    // "notfacebook.com" isn't Facebook.
    #expect(SourceDetector.source(of: SourceClues(fileName: "a.jpg", whereFroms: ["https://notfacebook.com/a.jpg"])) == .downloaded)
    #expect(SourceDetector.source(of: SourceClues(fileName: "a.pdf", whereFroms: ["someone@example.com", "Invoice", "message:%3Cid@example.com%3E"])) == .app("Mail"))
}

@Test func anAppNotKnownToSaveFilesSaysNothing() {
    // Preview marks the screenshots it edits.
    #expect(SourceDetector.source(of: SourceClues(fileName: "edited.jpg", quarantineAgent: "Preview")) == .unknown)
    #expect(SourceDetector.quarantineAgent("0083;65f41a2b;Safari;1D6C") == "Safari")
    #expect(SourceDetector.quarantineAgent("0083;65f41a2b;;") == nil)
}

@Test func readsWhatMacOSNotedWhenAFileArrived() async throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let chat = try write("pdf", to: root.appending(path: "notes.pdf"))
    setAttribute("com.apple.quarantine", Data("0083;65f41a2b;WhatsApp;".utf8), on: chat)
    let shot = try write("png", to: root.appending(path: "Bildschirmfoto.png"))
    setAttribute("com.apple.metadata:kMDItemIsScreenCapture", try plist(true), on: shot)
    let download = try write("zip", to: root.appending(path: "tool.zip"))
    setAttribute("com.apple.metadata:kMDItemWhereFroms", try plist(["https://example.com/tool.zip", "https://example.com/"]), on: download)
    try write("txt", to: root.appending(path: "mine.txt"))

    let items = try await MediaMetadataReader.read(try FolderScanner.scan([root]))
    let sources = Dictionary(uniqueKeysWithValues: items.map { ($0.file.name, $0.source) })

    #expect(sources == ["notes.pdf": .app("WhatsApp"), "Bildschirmfoto.png": .screenshot, "tool.zip": .downloaded, "mine.txt": .unknown])
}

@Test func readsTheMarkFacebookLeavesInAPhoto() async throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    try writePhoto(to: root.appending(path: "a.jpg"), taken: nil, properties: [
        kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCSpecialInstructions: "FBMD0a000a6d0300004b0e0000"],
    ])
    try writePhoto(to: root.appending(path: "b.jpg"), taken: "2024:03:15 10:30:00", make: "Apple", model: "iPhone 15 Pro")

    let items = try await MediaMetadataReader.read(try FolderScanner.scan([root]))
    let sources = Dictionary(uniqueKeysWithValues: items.map { ($0.file.name, $0.source) })

    #expect(sources == ["a.jpg": .app("Facebook"), "b.jpg": .camera("Apple iPhone 15 Pro")])
}

@Test func organizingBySourceTwiceChangesNothingTheSecondTime() async throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    try writePhoto(to: root.appending(path: "IMG_0001.jpg"), taken: "2024:03:15 10:30:00", make: "Apple", model: "iPhone 15 Pro")
    try writePhoto(to: root.appending(path: "trip/IMG-20240315-WA0001.jpg"), taken: nil)
    try writePhoto(to: root.appending(path: "Screenshot 2024-03-15 at 10.30.00.png"), taken: nil)
    let download = try write("pdf", to: root.appending(path: "manual.pdf"))
    setAttribute("com.apple.metadata:kMDItemWhereFroms", try plist(["https://example.com/manual.pdf"]), on: download)
    try write("txt", to: root.appending(path: "mine.txt"))

    func plan() async throws -> [PlannedOperation] {
        let items = try await MediaMetadataReader.read(try FolderScanner.scan([root]))
        return OrganizePlanner.bySource(items, into: root, videosSeparately: false, kind: .move)
    }

    let first = try await plan()
    #expect(Set(first.map(\.group)) == ["Apple iPhone 15 Pro", "WhatsApp", "Screenshots", "Downloaded", "Unknown Source"])
    #expect(FileOperationExecutor.execute(first, title: "Source").failures.isEmpty)
    #expect(exists(root.appending(path: "WhatsApp/IMG-20240315-WA0001.jpg")))
    // Moving kept what macOS noted, so the download is still known as one.
    #expect(exists(root.appending(path: "Downloaded/manual.pdf")))
    #expect(try await plan().isEmpty)
}

// MARK: People and types

@Test func groupPhotosCopyToOthersBeforeMovingToTheMainPerson() {
    let file = ScannedFile(url: URL(filePath: "/tmp/photos/party.jpg"), size: 10)
    let plan = OrganizePlanner.byPeople(
        [PhotoPeople(file: file, people: [
            PersonInPhoto(name: "Sara", prominence: 0.05),
            PersonInPhoto(name: "Omar", prominence: 0.2),
        ])],
        into: URL(filePath: "/tmp/photos/People"),
        kind: .move,
        copyToEveryPerson: true
    )
    #expect(plan.map(\.kind) == [.copy, .move])
    #expect(plan.map(\.group) == ["Sara", "Omar"])
}

@Test func copyingAgainSkipsCopiesAlreadyMade() async throws {
    let folder = FolderScanner.canonicalURL(try makeFolder())
    defer { try? FileManager.default.removeItem(at: folder) }
    try writePhoto(to: folder.appending(path: "a.jpg"), taken: "2024:03:05 10:00:00")
    try writePhoto(to: folder.appending(path: "b.jpg"), taken: "2023:12:31 23:59:00")
    let destination = folder.appending(path: "Sorted")

    let items = try await MediaMetadataReader.read(try FolderScanner.scan([folder]))
    let first = OrganizePlanner.byDate(items, into: destination, style: .year, fallbackToFileDate: false, videosSeparately: false, kind: .copy)
    #expect(first.count == 2)
    #expect(FileOperationExecutor.execute(first, title: "Copy").failures.isEmpty)

    let existing = try FolderScanner.scan([destination])
    let again = OrganizePlanner.byDate(items, into: destination, style: .year, fallbackToFileDate: false, videosSeparately: false, kind: .copy)
    #expect(OrganizePlanner.droppingCopiesAlreadyMade(again, existing: existing).isEmpty)

    // A move still runs, so that it can take a numbered name rather than vanish from the plan.
    let moves = OrganizePlanner.byDate(items, into: destination, style: .year, fallbackToFileDate: false, videosSeparately: false, kind: .move)
    #expect(OrganizePlanner.droppingCopiesAlreadyMade(moves, existing: existing).count == 2)
}

@Test func sortsFilesIntoTypeFolders() {
    #expect(FileCategory.of(URL(filePath: "/x/report.PDF")) == .documents)
    #expect(FileCategory.of(URL(filePath: "/x/Setup.dmg")) == .installers)
    #expect(FileCategory.of(URL(filePath: "/x/clip.MOV")) == .videos)
    #expect(FileCategory.of(URL(filePath: "/x/song.mp3")) == .audio)
    #expect(FileCategory.of(URL(filePath: "/x/budget.xlsx")) == .spreadsheets)
    #expect(FileCategory.of(URL(filePath: "/x/README")) == .other)
}

@Test func folderNamesAreSafe() {
    #expect(OrganizePlanner.folderName("AC/DC: Live") == "AC-DC- Live")
    #expect(OrganizePlanner.folderName("..hidden") == "hidden")
    #expect(OrganizePlanner.folderName("   ") == "Unnamed")
}

@Test func clusteringSeparatesTwoDistinctGroups() {
    let a = (0..<32).map { $0 < 16 ? Float(1) : 0 }
    let b = (0..<32).map { $0 >= 16 ? Float(1) : 0 }
    func noisy(_ base: [Float]) -> [Float] { base.map { $0 + Float.random(in: -0.15...0.15) } }
    let vectors = (0..<10).map { _ in noisy(a) } + (0..<7).map { _ in noisy(b) }

    let clusters = FaceClustering.cluster(FaceClustering.centered(vectors), threshold: 0.5)

    #expect(clusters.map(\.count) == [10, 7])
    #expect(Set(clusters[0]) == Set(0..<10))
}

@Test func aPhotoWithoutFacesGivesNoFaces() throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appending(path: "sky.jpg")
    try writePhoto(to: url, taken: nil)

    #expect(FaceAnalyzer.detectFaces(in: url).isEmpty)
}

@Test func historySurvivesARestart() throws {
    let root = try makeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "history.json")
    let entry = JournalEntry(
        id: UUID(), date: Date(), title: "Photos by Date",
        operations: [JournalOperation(kind: .move, source: "/a", destination: "/b")], createdFolders: [], undone: false
    )

    let store = JournalStore(fileURL: file)
    store.add(entry)
    store.markUndone(entry.id)

    let reopened = JournalStore(fileURL: file)
    #expect(reopened.entries.map(\.id) == [entry.id])
    #expect(reopened.entries[0].undone)
}
