import Foundation
import Testing
@testable import OwnSpaceCore

/// A throwaway home folder, so tests never touch the real one.
private func makeHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory.appending(path: "ownspace-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home
}

private func write(_ bytes: Int, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(count: bytes).write(to: url)
}

@Test func scanListsChildrenWithSizesLargestFirst() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    try write(100_000, to: home.appending(path: "Library/Caches/com.small.app/a"))
    try write(900_000, to: home.appending(path: "Library/Caches/com.big.app/nested/b"))
    try write(10, to: home.appending(path: "Library/Caches/.DS_Store"))
    try write(50_000, to: home.appending(path: "Library/Caches/com.apple.Music/c"))

    let result = await Scanner.scan(home: home, categories: [.userCaches])

    #expect(result.items.map(\.name) == ["com.big.app", "com.small.app"])
    #expect(result.items[0].size >= 900_000)
    #expect(result.size(of: .userCaches) == result.totalSize)
}

@Test func missingFoldersAreSkippedQuietly() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let result = await Scanner.scan(home: home)

    #expect(result.items.isEmpty)
    #expect(result.unreadable.isEmpty)
}

@Test func cleanerDeletesTrashItemsAndRefusesOutsiders() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let inTrash = home.appending(path: ".Trash/old.zip")
    let outside = home.appending(path: "Documents/keep.txt")
    try write(4096, to: inTrash)
    try write(4096, to: outside)

    let result = Cleaner.clean([
        CleanupItem(url: inTrash, category: .trash, size: 4096),
        CleanupItem(url: outside, category: .trash, size: 4096),
        CleanupItem(url: home.appending(path: ".Trash/../Documents/keep.txt"), category: .trash, size: 4096),
        CleanupItem(url: home.appending(path: ".Trash"), category: .trash, size: 4096),
    ], home: home)

    #expect(!FileManager.default.fileExists(atPath: inTrash.path))
    #expect(FileManager.default.fileExists(atPath: outside.path))
    #expect(FileManager.default.fileExists(atPath: home.appending(path: ".Trash").path))
    #expect(result.freed == 4096)
    #expect(result.failures.count == 3)
}

// MARK: What cleaning takes, and what it leaves

/// Moves into a folder in the throwaway home instead of the real Trash.
private func fakeTrash(in home: URL) -> Cleaner.Trash {
    let bin = home.appending(path: "FakeTrash")
    return { url in
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let target = bin.appending(path: "\(UUID().uuidString)-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }
}

private func makeOld(_ url: URL, days: Double) throws {
    let date = Date().addingTimeInterval(-days * 24 * 60 * 60)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

@Test func xcodeArchivesAndDeviceSupportWaitForTheUser() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let xcode = home.appending(path: "Library/Developer/Xcode")
    try write(50_000, to: xcode.appending(path: "DerivedData/App-abc/Build/x"))
    try write(50_000, to: xcode.appending(path: "Archives/2026-01-02/App.xcarchive/x"))
    try write(50_000, to: xcode.appending(path: "iOS DeviceSupport/18.0 (22A100)/x"))

    let result = await Scanner.scan(home: home, categories: [.xcode])

    #expect(Set(result.items.map(\.name)) == ["App-abc", "2026-01-02", "18.0 (22A100)"])
    #expect(result.oneClick(in: [.xcode]).map(\.name) == ["App-abc"])
}

@Test func onlyKnownToolCachesAreListedFromDotCache() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    try write(50_000, to: home.appending(path: ".cache/uv/wheels/x"))
    try write(50_000, to: home.appending(path: ".cache/puppeteer/chrome/x"))
    try write(50_000, to: home.appending(path: ".cache/my-worktrees/feature/.git/HEAD"))
    try write(50_000, to: home.appending(path: ".cache/huggingface/token"))

    let result = await Scanner.scan(home: home, categories: [.packageCaches])

    #expect(Set(result.items.map(\.name)) == ["uv", "puppeteer"])
}

@Test func appleCachesWithoutThePrefixAreLeftAlone() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let caches = home.appending(path: "Library/Caches")
    for name in ["GeoServices", "CloudKit", "com.apple.Safari", "com.example.app"] {
        try write(50_000, to: caches.appending(path: "\(name)/x"))
    }

    let result = await Scanner.scan(home: home, categories: [.userCaches])

    #expect(result.items.map(\.name) == ["com.example.app"])
}

@Test func cachesOfOpenAppsWaitForTheUser() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let caches = home.appending(path: "Library/Caches")
    let names = ["com.example.Editor", "com.example.Editor.ShipIt", "Google", "Docker Desktop", "cursor-compile-cache", "com.example.closed"]
    for name in names { try write(50_000, to: caches.appending(path: "\(name)/x")) }
    let running = [
        RunningApp(bundleID: "com.example.Editor", name: "Editor"),
        RunningApp(bundleID: "com.google.Chrome", name: "Google Chrome"),
        RunningApp(bundleID: "com.docker.docker", name: "Docker Desktop"),
        // An app whose own name differs from its bundle's, as some forks and rebrands do.
        RunningApp(bundleID: "com.todesktop.123", name: "Grok Build", fileName: "Cursor"),
    ]

    let result = await Scanner.scan(home: home, categories: [.userCaches], running: running)
    let caution = Dictionary(uniqueKeysWithValues: result.items.map { ($0.name, $0.caution) })

    #expect(caution["com.example.Editor"] == .inUse("Editor"))
    #expect(caution["com.example.Editor.ShipIt"] == .inUse("Editor"))
    #expect(caution["Google"] == .inUse("Google Chrome"))
    #expect(caution["Docker Desktop"] == .inUse("Docker Desktop"))
    #expect(caution["cursor-compile-cache"] == .inUse("Grok Build (Cursor)"))
    #expect(caution["com.example.closed"] == .some(nil))
    #expect(result.oneClick(in: [.userCaches]).map(\.name) == ["com.example.closed"])
}

@Test func xcodeFilesAreInUseWhileXcodeIsOpen() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    try write(50_000, to: home.appending(path: "Library/Developer/Xcode/DerivedData/App-abc/x"))

    let result = await Scanner.scan(
        home: home, categories: [.xcode], running: [RunningApp(bundleID: "com.apple.dt.Xcode", name: "Xcode")]
    )

    #expect(result.items.map(\.caution) == [.inUse("Xcode")])
}

@Test func localHistoryStaysWhenJetBrainsCachesAreCleaned() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let jetBrains = home.appending(path: "Library/Caches/JetBrains")
    let history = jetBrains.appending(path: "WebStorm2026.1/LocalHistory/changes.storageData")
    let index = jetBrains.appending(path: "WebStorm2026.1/index")
    let otherIDE = jetBrains.appending(path: "IntelliJIdea2025.3/caches")
    try write(10_000, to: history)
    try write(90_000, to: index.appending(path: "big"))
    try write(40_000, to: otherIDE.appending(path: "x"))

    let result = await Scanner.scan(home: home, categories: [.userCaches])
    let item = try #require(result.items.first)

    #expect(item.name == "JetBrains")
    #expect(item.note == "Keeps the IDE's Local History")
    #expect(Set(item.parts.map(\.lastPathComponent)) == ["index", "caches"])
    #expect(item.size == Scanner.allocatedSize(of: index) + Scanner.allocatedSize(of: otherIDE))

    let cleaned = Cleaner.clean([item], home: home, trash: fakeTrash(in: home))

    #expect(cleaned.failures.isEmpty)
    #expect(cleaned.operations.count == 2)
    #expect(exists(history))
    #expect(!exists(index))
    #expect(!exists(otherIDE))
}

@Test func onlyLogsMoreThanAWeekOldGo() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let logs = home.appending(path: "Library/Logs")
    let files: [(String, Double)] = [
        ("OldApp/a.log", 30), ("Mixed/old.log", 30), ("Mixed/new.log", 0),
        ("NewApp/n.log", 0), ("top-old.log", 30), ("top-new.log", 0),
    ]
    for (path, days) in files {
        try write(50_000, to: logs.appending(path: path))
        try makeOld(logs.appending(path: path), days: days)
    }

    let result = await Scanner.scan(home: home, categories: [.logs])
    let items = Dictionary(uniqueKeysWithValues: result.items.map { ($0.name, $0) })

    #expect(Set(items.keys) == ["OldApp", "Mixed", "top-old.log"])
    #expect(items["OldApp"]?.parts == [])
    #expect(items["Mixed"]?.parts.map(\.lastPathComponent) == ["old.log"])
    #expect(items["Mixed"]?.note == "Only logs more than a week old")
}

@Test func cleaningRecordsWhereEachItemWentAndSparesAppsOpenedSinceTheScan() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let caches = home.appending(path: "Library/Caches")
    for name in ["com.example.a", "com.example.b", "com.example.c"] {
        try write(50_000, to: caches.appending(path: "\(name)/x"))
    }
    // c was open during the scan, so ticking it was a choice; b opened afterwards.
    let result = await Scanner.scan(home: home, categories: [.userCaches], running: [RunningApp(bundleID: "com.example.c", name: "C")])
    let openNow = [RunningApp(bundleID: "com.example.b", name: "B"), RunningApp(bundleID: "com.example.c", name: "C")]

    let cleaned = Cleaner.clean(result.items, home: home, running: openNow, trash: fakeTrash(in: home))

    #expect(cleaned.skipped.map(\.name) == ["com.example.b"])
    #expect(Set(cleaned.operations.map(\.source.lastPathComponent)) == ["com.example.a", "com.example.c"])
    for operation in cleaned.operations {
        #expect(!exists(operation.source))
        #expect(operation.trashedTo.map(exists) == true)
    }
    #expect(exists(caches.appending(path: "com.example.b")))
    #expect(cleaned.trashed > 0)
}

@Test func partsOutsideTheItemOrHoldingKeptWorkAreRefused() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let caches = home.appending(path: "Library/Caches")
    let outside = home.appending(path: "Documents/keep.txt")
    let history = caches.appending(path: "JetBrains/WebStorm2026.1/LocalHistory/x")
    try write(4096, to: outside)
    try write(4096, to: history)

    let cleaned = Cleaner.clean([
        CleanupItem(url: caches.appending(path: "com.example.a"), category: .userCaches, size: 1, parts: [outside]),
        CleanupItem(url: caches.appending(path: "JetBrains"), category: .userCaches, size: 1,
                    parts: [caches.appending(path: "JetBrains/WebStorm2026.1")]),
        CleanupItem(url: caches.appending(path: "JetBrains"), category: .userCaches, size: 1),
    ], home: home, trash: fakeTrash(in: home))

    #expect(cleaned.operations.isEmpty)
    #expect(cleaned.failures.count == 3)
    #expect(exists(outside))
    #expect(exists(history))
}

@Test func aFolderThatCantBeReadIsReportedNotShownAsEmpty() async throws {
    let home = try makeHome()
    let trash = home.appending(path: ".Trash")
    try write(4096, to: trash.appending(path: "old.zip"))
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: trash.path)
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: trash.path)
        try? FileManager.default.removeItem(at: home)
    }

    let result = await Scanner.scan(home: home, categories: [.trash, .logs])

    #expect(result.needsAccess(.trash))
    #expect(!result.needsAccess(.logs))
    #expect(result.items.isEmpty)
}

@Test func sizeLeavesOutWhatOtherFilesShare() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let fm = FileManager.default
    let store = home.appending(path: "Library/pnpm/store/v11")
    let project = home.appending(path: "project")
    let mb = 1_000_000
    // Random bytes, so nothing about them can be stored smaller.
    func random(_ name: String) throws -> URL {
        let url = store.appending(path: name)
        try fm.createDirectory(at: store, withIntermediateDirectories: true)
        try Data((0..<mb).map { _ in UInt8.random(in: 0...255) }).write(to: url)
        return url
    }
    _ = try random("only-here")
    let copied = try random("copied")
    let linked = try random("linked")
    let linkedInside = try random("linked-inside")
    try fm.createDirectory(at: project, withIntermediateDirectories: true)
    try fm.copyItem(at: copied, to: project.appending(path: "copied"))
    try fm.linkItem(at: linked, to: project.appending(path: "linked"))
    try fm.linkItem(at: linkedInside, to: store.appending(path: "linked-inside-2"))

    let item = try #require(await Scanner.scan(home: home, categories: [.packageCaches]).items.first)

    // The file only the store has, and the one whose links are all in the store, once.
    #expect(item.size >= Int64(2 * mb))
    #expect(item.size < Int64(2 * mb + mb / 2))
    #expect(Scanner.allocatedSize(of: store) >= Int64(5 * mb))
}

@Test func aSharedCopyInTheTrashIsStillListed() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let original = home.appending(path: "Documents/movie.mov")
    try write(500_000, to: original)
    try FileManager.default.createDirectory(at: home.appending(path: ".Trash"), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: original, to: home.appending(path: ".Trash/movie copy.mov"))

    let items = await Scanner.scan(home: home, categories: [.trash]).items

    #expect(items.map(\.name) == ["movie copy.mov"])
}

@Test func oneClickLeavesItemsThatGiveNothingBack() {
    let shared = CleanupItem(url: URL(filePath: "/h/.cache/uv"), category: .packageCaches, size: 0)
    let real = CleanupItem(url: URL(filePath: "/h/.cache/pip"), category: .packageCaches, size: 10)
    #expect(ScanResult(items: [shared, real]).oneClick(in: [.packageCaches]) == [real])
}

@Test func titlesNameTheToolBehindBareFolders() {
    func title(_ path: String, _ category: JunkCategory) -> String {
        CleanupItem(url: URL(filePath: "/Users/someone/" + path), category: category, size: 1).title
    }
    #expect(title(".gradle/caches/8.13", .packageCaches) == "Gradle 8.13")
    #expect(title("Library/pnpm/store/v11", .packageCaches) == "pnpm v11")
    #expect(title(".npm/_cacache/content-v2", .packageCaches) == "npm content-v2")
    #expect(title(".cache/uv", .packageCaches) == "uv")
    #expect(title("Library/Caches/Google", .userCaches) == "Google")
}

@Test func diskSpaceStaysWithinTheDisk() throws {
    let disk = try #require(DiskSpace(name: "Disk", total: 100, free: 30))
    #expect(disk.used == 70)
    #expect(disk.fraction(25) == 0.25)
    #expect(disk.fraction(500) == 1)
    #expect(DiskSpace(name: "Disk", total: 100, free: 300)?.used == 0)
    #expect(DiskSpace(name: "Disk", total: 0, free: 0) == nil)

    let real = try #require(DiskSpace.current())
    #expect(real.free > 0 && real.free < real.total)
}
