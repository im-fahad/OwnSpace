import Foundation

/// A kind of junk, and where it lives under the home folder.
public enum JunkCategory: String, CaseIterable, Identifiable, Sendable {
    case userCaches
    case logs
    case xcode
    case simulators
    case packageCaches
    case trash

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .userCaches: "App caches"
        case .logs: "Logs"
        case .xcode: "Xcode"
        case .simulators: "Simulators"
        case .packageCaches: "Package caches"
        case .trash: "Trash"
        }
    }

    public var symbol: String {
        switch self {
        case .userCaches: "shippingbox"
        case .logs: "doc.text"
        case .xcode: "hammer"
        case .simulators: "iphone"
        case .packageCaches: "cube.box"
        case .trash: "trash"
        }
    }

    public var detail: String {
        switch self {
        case .userCaches: "Apps rebuild these when needed. Caches of apps that are open are left for you to check."
        case .logs: "Diagnostic logs more than a week old. Newer ones stay, since apps may still be writing them."
        case .xcode: "Build files Xcode makes again. Archives and device support are left unticked: an archive can't be made again."
        case .simulators: "Simulator caches. Your simulators and their data are left alone."
        case .packageCaches: "Downloaded packages from npm, pnpm, Gradle, uv and others. They download again on demand."
        case .trash: "Files already in the Trash. Clearing these deletes them for good."
        }
    }

    /// Folders whose children are listed as separate items, relative to the home folder.
    public var folders: [String] {
        switch self {
        case .userCaches: ["Library/Caches"]
        case .logs: ["Library/Logs"]
        case .xcode: [
            "Library/Developer/Xcode/DerivedData",
            "Library/Developer/Xcode/Archives",
            "Library/Developer/Xcode/iOS DeviceSupport",
            "Library/Developer/Xcode/watchOS DeviceSupport",
            "Library/Developer/Xcode/Products",
        ]
        case .simulators: ["Library/Developer/CoreSimulator/Caches"]
        case .packageCaches: [
            ".npm/_cacache",
            "Library/pnpm/store",
            ".gradle/caches",
            ".cache",
        ]
        case .trash: [".Trash"]
        }
    }

    /// The tool behind each folder whose children have names that say little by themselves, such as
    /// "8.13" or "v11".
    var toolNames: [String: String] {
        switch self {
        case .packageCaches: [".npm/_cacache": "npm", "Library/pnpm/store": "pnpm", ".gradle/caches": "Gradle"]
        default: [:]
        }
    }

    /// Children of `folder` left out of the listing.
    ///
    /// Apple's caches and logs are managed by macOS, and reading many of them sets off privacy prompts
    /// (Music, Photos, Safari), so OwnSpace does not touch them, with or without the `com.apple.` prefix.
    /// `~/.cache` is shared by all kinds of tools, and some keep more than a cache there (git checkouts,
    /// downloaded models, sign-ins), so only caches of known tools are listed from it.
    public func skips(_ name: String, in folder: String) -> Bool {
        if name == ".DS_Store" { return true }
        switch self {
        case .userCaches, .logs:
            return name.hasPrefix("com.apple.") || Self.appleFolders.contains(name)
        case .packageCaches where folder == ".cache":
            return !Self.toolCaches.contains(name)
        default:
            return false
        }
    }

    /// Why one-click cleaning leaves everything in `folder` for the user to tick. Nil when it is safe.
    public func caution(forFolder folder: String) -> String? {
        switch folder {
        case "Library/Developer/Xcode/Archives":
            "An archive can't be made again: it holds a build you shipped and the symbols that make its crash reports readable."
        case "Library/Developer/Xcode/iOS DeviceSupport", "Library/Developer/Xcode/watchOS DeviceSupport":
            "Xcode copies this from your device again the next time you connect it, which can take a while."
        default:
            nil
        }
    }

    /// Paths inside the category folder that hold the user's own work and are never cleaned, with what
    /// the item's row says about them. `*` stands for any one name.
    public var kept: [(pattern: String, note: String)] {
        switch self {
        case .userCaches: [
            // JetBrains keeps Local History, the record of every edit, in its cache folder. Its own
            // Invalidate Caches leaves it alone unless asked.
            ("JetBrains/*/LocalHistory", "Keeps the IDE's Local History"),
            // Poetry keeps each project's virtual environment in its cache folder.
            ("pypoetry/virtualenvs", "Keeps Poetry's virtual environments"),
        ]
        default: []
        }
    }

    /// Files newer than this stay, since an app may still be writing them.
    public var minimumAge: TimeInterval? {
        self == .logs ? 7 * 24 * 60 * 60 : nil
    }

    /// Apps that use everything in the category while they are open.
    public var ownerApps: [String] {
        switch self {
        case .xcode: ["com.apple.dt.Xcode"]
        case .simulators: ["com.apple.iphonesimulator"]
        default: []
        }
    }

    /// Whether a child's name says which app it belongs to, as cache and log folders usually do.
    var namedAfterApps: Bool { self == .userCaches || self == .logs }

    /// Trash items are already discarded, so they are deleted rather than moved back into the Trash.
    public var deletesPermanently: Bool { self == .trash }

    /// Apple's own folders in `~/Library/Caches` and `~/Library/Logs` that lack the `com.apple.` prefix.
    /// System services that are always running own them.
    static let appleFolders: Set<String> = [
        "akd", "AMSDataMigratorTool", "Animoji", "askpermissiond", "CloudKit", "FamilyCircle",
        "familycircled", "GameKit", "GeoServices", "Metadata", "parsecd", "PassKit", "ssu",
        "storeassetd", "TemporaryItems",
    ]

    /// Folders in `~/.cache` that belong to package managers and developer tools and hold nothing but
    /// downloads they fetch again on demand.
    static let toolCaches: Set<String> = [
        "black", "composer", "coursier", "Cypress", "deno", "electron", "fontconfig", "go-build",
        "golangci-lint", "gstreamer-1.0", "mesa_shader_cache", "mise", "ms-playwright", "node",
        "node-gyp", "pip", "pnpm", "pre-commit", "prisma", "puppeteer", "sccache", "selenium",
        "turbo", "typescript", "uv", "vscode-ripgrep", "yarn", "zig",
    ]
}
