import AppKit
import Foundation
import Observation
import OwnSpaceCore
import OwnSpaceOrganizer

@MainActor @Observable
final class AppModel {
    private(set) var result = ScanResult()
    private(set) var isBusy = false
    private(set) var hasScanned = false
    /// How full the disk is, read again with every scan.
    private(set) var disk: DiskSpace?
    var selection: Set<URL> = []
    var lastClean: CleanResult?

    func scan() async {
        isBusy = true
        disk = await Task.detached { DiskSpace.current() }.value
        result = await Scanner.scan(running: Self.runningApps())
        // Keep only selections that still exist after the rescan.
        selection = selection.intersection(result.items.map(\.url))
        hasScanned = true
        isBusy = false
    }

    func selectedItems(in category: JunkCategory) -> [CleanupItem] {
        result.items(in: category).filter { selection.contains($0.url) }
    }

    func selectedSize(in category: JunkCategory) -> Int64 {
        selectedItems(in: category).reduce(0) { $0 + $1.size }
    }

    func toggle(_ item: CleanupItem) {
        if selection.contains(item.url) { selection.remove(item.url) } else { selection.insert(item.url) }
    }

    /// Select All ticks the items without a warning; those are for the user to tick one by one.
    func selectAll(in category: JunkCategory, _ on: Bool) {
        let items = result.items(in: category)
        if on {
            selection.formUnion(items.filter { $0.caution == nil }.map(\.url))
        } else {
            selection.subtract(items.map(\.url))
        }
    }

    /// What Smart Scan cleans in one go: everything except the Trash, which only empties on purpose.
    static let smartCategories: [JunkCategory] = [.userCaches, .logs, .xcode, .simulators, .packageCaches]

    /// The items Smart Scan cleans: those in its categories without a warning.
    var smartItems: [CleanupItem] { result.oneClick(in: Self.smartCategories) }
    var smartSize: Int64 { smartItems.reduce(0) { $0 + $1.size } }

    /// Items in Smart Scan's categories that it leaves for the user to look at.
    var reviewItems: [CleanupItem] {
        result.items.filter { Self.smartCategories.contains($0.category) && $0.caution != nil }
    }
    var reviewCount: Int { reviewItems.count }
    var reviewSize: Int64 { reviewItems.reduce(0) { $0 + $1.size } }

    /// Where the user lands when they ask what needs a look: the category with the most of it.
    var mostToReview: JunkCategory? {
        Dictionary(grouping: reviewItems, by: \.category)
            .mapValues { $0.reduce(0) { $0 + $1.size } }
            .max { $0.value < $1.value }?.key
    }

    func size(of categories: [JunkCategory]) -> Int64 {
        categories.reduce(0) { $0 + result.size(of: $1) }
    }

    func cleanSmart(recordingIn activity: ActivityModel) async {
        await clean(smartItems, title: "Smart Scan clean", recordingIn: activity)
    }

    /// Cleans what is ticked on that category's screen, and nothing ticked on other screens.
    func cleanSelected(in category: JunkCategory, recordingIn activity: ActivityModel) async {
        let title = category == .trash ? "Deleted from the Trash" : "Cleaned \(category.title)"
        await clean(selectedItems(in: category), title: title, recordingIn: activity)
    }

    private func clean(_ items: [CleanupItem], title: String, recordingIn activity: ActivityModel) async {
        guard !items.isEmpty, !isBusy else { return }
        isBusy = true
        // Read again now: an app opened since the scan keeps its cache.
        let running = Self.runningApps()
        let clean = await Task.detached { Cleaner.clean(items, running: running) }.value
        selection.subtract(items.map(\.url))
        activity.record(JournalEntry(title: title, operations: clean.operations.map { operation in
            JournalOperation(
                kind: operation.trashedTo == nil ? .delete : .trash,
                source: operation.source.path,
                destination: operation.trashedTo?.path ?? ""
            )
        }))
        lastClean = clean
        isBusy = false
        await scan()
    }

    static func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.map { app in
            // A bare program, such as a helper that runs on node, has its file here. Its name says
            // nothing about which app it is, and "node" would match node-gyp's cache.
            let bundle = app.bundleURL.flatMap { $0.pathExtension == "app" ? $0 : nil }
            return RunningApp(
                bundleID: app.bundleIdentifier, name: app.localizedName,
                fileName: bundle?.deletingPathExtension().lastPathComponent
            )
        }
    }
}

extension Int64 {
    /// "45.5 GB", and "0 bytes" rather than the formatter's "Zero KB".
    var bytes: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: self)
    }
}
