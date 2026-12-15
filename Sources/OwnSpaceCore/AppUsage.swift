import Foundation

/// An app that is open, as the app layer reads it from NSWorkspace.
public struct RunningApp: Hashable, Sendable {
    public let bundleID: String?
    /// The name the app gives itself, which is not always the one on its bundle.
    public let name: String?
    /// The bundle's file name without `.app`, as Finder shows it in Applications.
    public let fileName: String?

    public init(bundleID: String?, name: String?, fileName: String? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.fileName = fileName
    }

    var displayName: String {
        if let name, let fileName, name.lowercased() != fileName.lowercased() { return "\(name) (\(fileName))" }
        return name ?? fileName ?? bundleID ?? "An app"
    }
}

public enum AppUsage {
    /// The open app that uses the item named `name` in `category`, if any.
    ///
    /// Cache and log folders are named after their app in a few ways: the bundle ID
    /// (`com.microsoft.VSCode`), the bundle ID plus `.ShipIt` for a pending update, the vendor
    /// (`Google`, `JetBrains`), or the app's name, alone or as the start of the name
    /// (`Docker Desktop`, `cursor-compile-cache`). A wrong match only leaves an item for the user to
    /// tick, so matching errs on the side of finding one.
    public static func app(using name: String, in category: JunkCategory, running: [RunningApp]) -> String? {
        if let owner = running.first(where: { app in category.ownerApps.contains { $0 == app.bundleID } }) {
            return owner.displayName
        }
        guard category.namedAfterApps else { return nil }

        var base = name.lowercased()
        if base.hasSuffix(".shipit") { base.removeLast(".shipit".count) }

        return running.first { app in
            if let id = app.bundleID?.lowercased() {
                if base == id || base.hasPrefix(id + ".") { return true }
                let parts = id.split(separator: ".")
                if !base.contains("."), parts.count >= 3, parts[1] != "apple", base == parts[1] { return true }
            }
            for appName in [app.name, app.fileName].compactMap({ $0?.lowercased() }) where appName.count >= 3 {
                if base == appName { return true }
                if base.hasPrefix(appName), let next = base.dropFirst(appName.count).first, " -_.".contains(next) {
                    return true
                }
            }
            return false
        }?.displayName
    }
}
