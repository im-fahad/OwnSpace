import Foundation

/// An app bundle found in an Applications folder.
public struct InstalledApp: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let bundleID: String?
    public let version: String?

    public init(url: URL, name: String, bundleID: String?, version: String?) {
        self.url = url
        self.name = name
        self.bundleID = bundleID
        self.version = version
    }

    /// Reads the bundle's Info.plist; nil if the URL is not an app bundle.
    public init?(url: URL) {
        guard url.pathExtension == "app", let bundle = Bundle(url: url) else { return nil }
        let info = bundle.infoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        self.init(
            url: url,
            name: name,
            bundleID: bundle.bundleIdentifier,
            version: info["CFBundleShortVersionString"] as? String
        )
    }
}

/// A file or folder an app left in the Library.
public struct Leftover: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    /// The Library folder it was found in, such as "Preferences".
    public let place: String
    public let size: Int64
    /// False for a folder that only looks related, such as one named after the vendor.
    public var certain: Bool = true
}

public enum Uninstaller {
    /// Where apps are looked for, relative to the root and the home folder.
    public static func appFolders(home: URL) -> [URL] {
        [URL(filePath: "/Applications", directoryHint: .isDirectory),
         home.appending(path: "Applications", directoryHint: .isDirectory)]
    }

    /// How a Library folder's children are matched to an app.
    struct Place {
        let folder: String
        /// Also match a child named exactly like the app, for folders apps name after themselves.
        var byName = false
        /// Match children that end in ".<bundle id>", as group containers do.
        var bySuffix = false
        /// Offer children named after the vendor or the app's first word as possibly related.
        var loosely = false
    }

    static let places: [Place] = [
        Place(folder: "Application Support", byName: true, loosely: true),
        Place(folder: "Caches", byName: true, loosely: true),
        Place(folder: "Logs", byName: true, loosely: true),
        Place(folder: "Preferences"),
        Place(folder: "Preferences/ByHost"),
        Place(folder: "Containers"),
        Place(folder: "Group Containers", bySuffix: true),
        Place(folder: "Application Scripts"),
        Place(folder: "Saved Application State"),
        Place(folder: "HTTPStorages"),
        Place(folder: "WebKit"),
        Place(folder: "Cookies"),
        Place(folder: "LaunchAgents"),
    ]

    /// Apps in the Applications folders and one level of subfolders, by name.
    public static func installedApps(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        folders: [URL]? = nil
    ) -> [InstalledApp] {
        let fm = FileManager.default
        var apps: [InstalledApp] = []
        for folder in folders ?? appFolders(home: home) {
            guard let children = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            for child in children {
                if child.pathExtension == "app" {
                    if let app = InstalledApp(url: child) { apps.append(app) }
                } else if (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                          let nested = try? fm.contentsOfDirectory(at: child, includingPropertiesForKeys: nil) {
                    apps += nested.filter { $0.pathExtension == "app" }.compactMap(InstalledApp.init(url:))
                }
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Apple's own apps and OwnSpace itself are never offered for removal.
    public static func canUninstall(_ app: InstalledApp) -> Bool {
        guard let id = app.bundleID?.lowercased() else { return true }
        return !id.hasPrefix("com.apple.") && id != "io.github.im-fahad.ownspace"
    }

    /// Words too common to suggest a folder belongs to an app.
    static let commonWords: Set<String> = [
        "apple", "com", "org", "net", "app", "apps", "mac", "macos", "github", "google", "microsoft",
        "the", "pro", "lite", "free", "helper", "desktop", "studio", "software", "inc", "llc",
    ]

    /// Words that may name an app's vendor folder: the bundle ID's vendor part (brave in com.brave.Browser)
    /// and the app name's first word, each at least 4 letters and not a common word.
    static func looseWords(bundleID: String, name: String) -> [String] {
        let parts = bundleID.split(separator: ".").map(String.init)
        let vendor = parts.count >= 3 ? parts[1] : nil
        let first = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first.map(String.init)
        return Array(Set([vendor, first].compactMap { $0?.lowercased() }
            .filter { $0.count >= 4 && !commonWords.contains($0) }))
    }

    /// Library items that belong to the app, largest first. Matching is by bundle ID, plus the
    /// app's exact name in folders apps name after themselves. Items that belong to another
    /// installed app with a longer bundle ID (com.foo.app.beta for com.foo.app) are left out.
    public static func leftovers(
        for app: InstalledApp,
        otherBundleIDs: [String] = [],
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [Leftover] {
        guard let bundleID = app.bundleID?.lowercased(), !bundleID.isEmpty else { return [] }
        let name = app.name.lowercased()
        let url = app.url.deletingPathExtension().lastPathComponent.lowercased()
        let more = otherBundleIDs.map { $0.lowercased() }.filter { $0 != bundleID && $0.hasPrefix(bundleID + ".") }
        let fm = FileManager.default
        var found: [URL: (place: String, certain: Bool)] = [:]
        let loose = looseWords(bundleID: bundleID, name: app.name)

        func belongsToOther(_ child: String) -> Bool {
            more.contains { child == $0 || child.hasPrefix($0 + ".") }
        }

        for place in places {
            let dir = home.appending(path: "Library/\(place.folder)", directoryHint: .isDirectory)
            guard let children = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for child in children {
                let lower = child.lowercased()
                var match = lower == bundleID || lower.hasPrefix(bundleID + ".")
                if place.byName { match = match || lower == name || lower == url }
                if place.bySuffix { match = match || lower.hasSuffix("." + bundleID) }
                guard !belongsToOther(lower) else { continue }
                let squashed = lower.filter { $0.isLetter || $0.isNumber }
                if match {
                    found[dir.appending(path: child)] = (place.folder, true)
                } else if place.loosely, !lower.hasPrefix("com.apple."),
                          loose.contains(where: { squashed.hasPrefix($0) }) {
                    found[dir.appending(path: child)] = (place.folder, false)
                } else if place.loosely, !lower.hasPrefix("com.apple.") {
                    // Vendors often nest their apps: Application Support/Google/AndroidStudio2026.1.
                    let vendorDir = dir.appending(path: child, directoryHint: .isDirectory)
                    for nested in nestedMatches(in: vendorDir, vendor: squashed, appName: app.name) {
                        found[vendorDir.appending(path: nested)] = ("\(place.folder)/\(child)", false)
                    }
                }
            }
        }

        return found
            .map { Leftover(url: $0.key, place: $0.value.place, size: Scanner.allocatedSize(of: $0.key), certain: $0.value.certain) }
            .sorted { ($0.certain ? 1 : 0, $0.size) > ($1.certain ? 1 : 0, $1.size) }
    }

    /// Children of a vendor folder that look like the app: they start with the app's whole name
    /// (AndroidStudio2026.1 for Android Studio), or equal the rest of it when the vendor is the
    /// first word (Chrome in Google for Google Chrome).
    static func nestedMatches(in vendorDir: URL, vendor: String, appName: String) -> [String] {
        func squash(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let words = appName.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let whole = squash(appName)
        let rest = words.count > 1 && squash(words[0]) == vendor ? squash(words.dropFirst().joined()) : nil
        guard whole.count >= 5 || (rest?.count ?? 0) >= 4,
              let children = try? FileManager.default.contentsOfDirectory(atPath: vendorDir.path) else { return [] }
        return children.filter { child in
            let c = squash(child)
            return (whole.count >= 5 && c.hasPrefix(whole)) || (rest.map { $0.count >= 4 && c == $0 } ?? false)
        }
    }

    /// Moves the app and the chosen leftovers to the Trash. Nothing is taken on trust: the app must
    /// sit in an Applications folder, and each leftover must be one `leftovers(for:)` finds now.
    public static func uninstall(
        _ app: InstalledApp,
        removingApp: Bool = true,
        leftovers chosen: [Leftover],
        otherBundleIDs: [String] = [],
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        appFolders folders: [URL]? = nil,
        remove: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) -> CleanResult {
        var result = CleanResult()
        let allowed = Set(leftovers(for: app, otherBundleIDs: otherBundleIDs, home: home).map(\.url))

        func trash(_ url: URL, size: Int64) {
            do {
                try remove(url)
                result.trashed += size
            } catch {
                result.failures.append(CleanFailure(url: url, message: error.localizedDescription))
            }
        }

        if removingApp {
            let parent = app.url.deletingLastPathComponent().standardizedFileURL.path
            let roots = (folders ?? appFolders(home: home)).map { $0.standardizedFileURL.path }
            let inAppsFolder = roots.contains { root in
                parent == root || parent.hasPrefix(root.hasSuffix("/") ? root : root + "/")
            }
            if canUninstall(app) && inAppsFolder && app.url.pathExtension == "app" {
                trash(app.url, size: Scanner.allocatedSize(of: app.url))
            } else {
                result.failures.append(CleanFailure(url: app.url, message: "Not an app OwnSpace can remove"))
            }
        }

        for leftover in chosen {
            if allowed.contains(leftover.url) {
                trash(leftover.url, size: leftover.size)
            } else {
                result.failures.append(CleanFailure(url: leftover.url, message: "Not a leftover of this app"))
            }
        }
        return result
    }
}
