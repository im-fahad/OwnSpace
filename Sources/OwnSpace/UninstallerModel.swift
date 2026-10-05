import AppKit
import Foundation
import Observation
import OwnSpaceCore

@MainActor @Observable
final class UninstallerModel {
    enum Sort: String, CaseIterable { case name = "Name", size = "Size" }

    private(set) var apps: [InstalledApp] = []
    /// Bundle IDs of every installed app, so one app's leftovers never include another's.
    private(set) var allBundleIDs: [String] = []
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isLoading = false
    private(set) var hasLoaded = false

    var query = ""
    var sort: Sort = .name
    var selected: URL? { didSet { if selected != oldValue { Task { await loadLeftovers() } } } }

    private(set) var leftovers: [Leftover] = []
    private(set) var isLoadingLeftovers = false
    var chosen: Set<URL> = []
    var removeApp = true
    var lastResult: (app: String, result: CleanResult)?

    var visibleApps: [InstalledApp] {
        let filtered = query.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || ($0.bundleID ?? "").localizedCaseInsensitiveContains(query)
        }
        switch sort {
        case .name: return filtered
        case .size: return filtered.sorted { (sizes[$0.url] ?? -1) > (sizes[$1.url] ?? -1) }
        }
    }

    var selectedApp: InstalledApp? { apps.first { $0.url == selected } }

    var chosenSize: Int64 {
        let extra = leftovers.filter { chosen.contains($0.url) }.reduce(0) { $0 + $1.size }
        return extra + (removeApp ? sizes[selected ?? URL(filePath: "/")] ?? 0 : 0)
    }

    /// The selected app's running instances, which must quit before it can go.
    var runningInstances: [NSRunningApplication] {
        guard let id = selectedApp?.bundleID else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
    }

    func load() async {
        isLoading = true
        let all = await Task.detached { Uninstaller.installedApps() }.value
        allBundleIDs = all.compactMap(\.bundleID)
        apps = all.filter(Uninstaller.canUninstall)
        if let selected, !apps.contains(where: { $0.url == selected }) { self.selected = nil }
        hasLoaded = true
        isLoading = false
        await measureApps()
    }

    /// App sizes come in one by one in the background; the list shows them as they arrive.
    private func measureApps() async {
        let pending = apps.map(\.url).filter { sizes[$0] == nil }
        await withTaskGroup(of: (URL, Int64).self) { group in
            for url in pending {
                group.addTask { (url, Scanner.allocatedSize(of: url)) }
            }
            for await (url, size) in group {
                sizes[url] = size
            }
        }
    }

    private func loadLeftovers() async {
        leftovers = []
        chosen = []
        removeApp = true
        guard let app = selectedApp else { return }
        isLoadingLeftovers = true
        let ids = allBundleIDs
        let found = await Task.detached { Uninstaller.leftovers(for: app, otherBundleIDs: ids) }.value
        guard app.url == selected else { return }
        leftovers = found
        // Only certain matches start checked; possibly related ones wait for the user.
        chosen = Set(found.filter(\.certain).map(\.url))
        isLoadingLeftovers = false
    }

    /// Selects a dropped app if it is one OwnSpace lists.
    func select(droppedURL url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        guard let app = apps.first(where: { $0.url.standardizedFileURL.path == path }) else { return false }
        query = ""
        selected = app.url
        return true
    }

    func uninstall() async {
        guard let app = selectedApp else { return }
        let picked = leftovers.filter { chosen.contains($0.url) }
        let removing = removeApp
        let ids = allBundleIDs
        isLoading = true
        let result = await Task.detached {
            Uninstaller.uninstall(app, removingApp: removing, leftovers: picked, otherBundleIDs: ids)
        }.value
        lastResult = (app.name, result)
        isLoading = false
        if removing && result.failures.allSatisfy({ $0.url != app.url }) {
            selected = nil
            sizes[app.url] = nil
        }
        await load()
        if selected != nil { await loadLeftovers() }
    }
}
