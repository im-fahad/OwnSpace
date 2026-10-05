import Foundation
import Testing
@testable import OwnSpaceCore

private func makeHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory.appending(path: "ownspace-uninstall-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home
}

private func write(_ bytes: Int, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(count: bytes).write(to: url)
}

/// A minimal app bundle with an Info.plist.
private func makeApp(_ name: String, id: String, in folder: URL) throws -> URL {
    let app = folder.appending(path: "\(name).app")
    let contents = app.appending(path: "Contents")
    try write(1000, to: contents.appending(path: "MacOS/\(name)"))
    let plist: [String: Any] = [
        "CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": name,
        "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.2",
    ]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        .write(to: contents.appending(path: "Info.plist"))
    return app
}

@Test func findsAppsIncludingOneFolderDeep() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let apps = home.appending(path: "Applications")
    _ = try makeApp("Zed", id: "dev.zed.Zed", in: apps)
    _ = try makeApp("Alpha", id: "com.example.alpha", in: apps.appending(path: "Tools"))

    let found = Uninstaller.installedApps(home: home, folders: [apps])

    #expect(found.map(\.name) == ["Alpha", "Zed"])
    #expect(found[0].bundleID == "com.example.alpha")
    #expect(found[0].version == "1.2")
}

@Test func matchesLeftoversByBundleIDAndExactName() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let lib = home.appending(path: "Library")
    let app = InstalledApp(url: home.appending(path: "Applications/Foo.app"), name: "Foo", bundleID: "com.example.Foo", version: nil)

    try write(5000, to: lib.appending(path: "Application Support/Foo/data"))
    try write(4000, to: lib.appending(path: "Caches/com.example.foo/cache"))
    try write(100, to: lib.appending(path: "Preferences/com.example.Foo.plist"))
    try write(100, to: lib.appending(path: "Preferences/ByHost/com.example.Foo.1234.plist"))
    try write(100, to: lib.appending(path: "Group Containers/TEAM123.com.example.Foo/x"))
    try write(100, to: lib.appending(path: "Saved Application State/com.example.Foo.savedState/w"))
    try write(100, to: lib.appending(path: "LaunchAgents/com.example.Foo.helper.plist"))
    // Not Foo's: a different app sharing a prefix, a beta that is installed, and a name in the wrong place.
    try write(100, to: lib.appending(path: "Preferences/com.example.Foobar.plist"))
    try write(100, to: lib.appending(path: "Preferences/com.example.Foo.beta.plist"))
    try write(100, to: lib.appending(path: "Preferences/Foo"))

    let found = Uninstaller.leftovers(for: app, otherBundleIDs: ["com.example.Foo.beta"], home: home).filter(\.certain)
    let names = Set(found.map { "\($0.place)/\($0.url.lastPathComponent)" })

    #expect(names == [
        "Application Support/Foo",
        "Caches/com.example.foo",
        "Preferences/com.example.Foo.plist",
        "Preferences/ByHost/com.example.Foo.1234.plist",
        "Group Containers/TEAM123.com.example.Foo",
        "Saved Application State/com.example.Foo.savedState",
        "LaunchAgents/com.example.Foo.helper.plist",
    ])
    #expect(found.first?.place == "Application Support")
}

@Test func appleAppsAndOwnSpaceAreNotRemovable() {
    let url = URL(filePath: "/Applications/X.app")
    #expect(!Uninstaller.canUninstall(InstalledApp(url: url, name: "Safari", bundleID: "com.apple.Safari", version: nil)))
    #expect(!Uninstaller.canUninstall(InstalledApp(url: url, name: "OwnSpace", bundleID: "io.github.im-fahad.ownspace", version: nil)))
    #expect(Uninstaller.canUninstall(InstalledApp(url: url, name: "Zed", bundleID: "dev.zed.Zed", version: nil)))
}

@Test func uninstallTrashesAppAndLeftoversButRefusesStrangers() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let apps = home.appending(path: "Applications")
    let appURL = try makeApp("Foo", id: "com.example.Foo", in: apps)
    let app = try #require(InstalledApp(url: appURL))
    let prefs = home.appending(path: "Library/Preferences/com.example.Foo.plist")
    let stranger = home.appending(path: "Documents/keep.txt")
    try write(100, to: prefs)
    try write(100, to: stranger)

    let leftovers = Uninstaller.leftovers(for: app, home: home)
    let result = Uninstaller.uninstall(
        app,
        leftovers: leftovers + [Leftover(url: stranger, place: "Preferences", size: 100)],
        home: home,
        appFolders: [apps],
        remove: { try FileManager.default.removeItem(at: $0) }
    )

    #expect(!FileManager.default.fileExists(atPath: appURL.path))
    #expect(!FileManager.default.fileExists(atPath: prefs.path))
    #expect(FileManager.default.fileExists(atPath: stranger.path))
    #expect(result.failures.map(\.url) == [stranger])
}

@Test func uninstallRefusesAppsOutsideApplicationsFolders() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let appURL = try makeApp("Foo", id: "com.example.Foo", in: home.appending(path: "Downloads"))
    let app = try #require(InstalledApp(url: appURL))

    let result = Uninstaller.uninstall(app, leftovers: [], home: home, appFolders: [home.appending(path: "Applications")],
                                       remove: { try FileManager.default.removeItem(at: $0) })

    #expect(FileManager.default.fileExists(atPath: appURL.path))
    #expect(result.failures.count == 1)
}

@Test func vendorFoldersAreOfferedAsPossiblyRelated() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let lib = home.appending(path: "Library")
    let app = InstalledApp(url: home.appending(path: "Applications/Brave Browser.app"), name: "Brave Browser", bundleID: "com.brave.Browser", version: nil)
    try write(9000, to: lib.appending(path: "Application Support/BraveSoftware/Brave-Browser/x"))
    try write(100, to: lib.appending(path: "Preferences/com.brave.Browser.plist"))
    try write(100, to: lib.appending(path: "Application Support/Google/x"))
    try write(100, to: lib.appending(path: "Preferences/BraveSoftware.plist"))

    let found = Uninstaller.leftovers(for: app, home: home)

    #expect(found.map(\.url.lastPathComponent) == ["com.brave.Browser.plist", "BraveSoftware"])
    #expect(found.map(\.certain) == [true, false])
}

@Test func looseWordsSkipShortAndCommonOnes() {
    #expect(Set(Uninstaller.looseWords(bundleID: "com.brave.Browser", name: "Brave Browser")) == ["brave"])
    #expect(Uninstaller.looseWords(bundleID: "com.google.Chrome", name: "Google Chrome").isEmpty)
    #expect(Set(Uninstaller.looseWords(bundleID: "com.jetbrains.intellij", name: "IntelliJ IDEA")) == ["jetbrains", "intellij"])
    #expect(Uninstaller.looseWords(bundleID: "dev.zed.Zed", name: "Zed").isEmpty)
}

@Test func appsNestedInVendorFoldersAreOfferedAsPossiblyRelated() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let support = home.appending(path: "Library/Application Support/Google")
    try write(100, to: support.appending(path: "AndroidStudio2026.1.1/x"))
    try write(100, to: support.appending(path: "Chrome/x"))
    try write(100, to: support.appending(path: "Chrome for Testing/x"))
    let studio = InstalledApp(url: home.appending(path: "Applications/Android Studio.app"), name: "Android Studio", bundleID: "com.google.android.studio", version: nil)
    let chrome = InstalledApp(url: home.appending(path: "Applications/Google Chrome.app"), name: "Google Chrome", bundleID: "com.google.Chrome", version: nil)

    let forStudio = Uninstaller.leftovers(for: studio, home: home)
    let forChrome = Uninstaller.leftovers(for: chrome, home: home)

    #expect(forStudio.map(\.url.lastPathComponent) == ["AndroidStudio2026.1.1"])
    #expect(forStudio.first?.place == "Application Support/Google")
    #expect(forStudio.first?.certain == false)
    #expect(forChrome.map(\.url.lastPathComponent) == ["Chrome"])
}
