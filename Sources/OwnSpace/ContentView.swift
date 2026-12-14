import AppKit
import OwnSpaceCore
import SwiftUI

/// What the sidebar can show.
enum Pane: Hashable {
    case smartScan
    case junk(JunkCategory)
    case uninstaller
    case duplicates
    case photos
    case sources
    case people
    case fileTypes
    case history

    var title: String {
        switch self {
        case .smartScan: "Smart Scan"
        case .junk(let category): category.title
        case .uninstaller: "Uninstaller"
        case .duplicates: "Duplicates"
        case .photos: "Photos by Date"
        case .sources: "By Source"
        case .people: "People"
        case .fileTypes: "File Types"
        case .history: "History"
        }
    }

    var gradient: [Color] {
        switch self {
        case .smartScan: Palette.smartScan
        case .junk(let category): category.gradient
        case .uninstaller: Palette.uninstaller
        case .duplicates: Palette.duplicates
        case .photos: Palette.photos
        case .sources: Palette.sources
        case .people: Palette.people
        case .fileTypes: Palette.fileTypes
        case .history: Palette.history
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var uninstaller = UninstallerModel()
    @State private var activity = ActivityModel()
    @State private var duplicates = DuplicatesModel()
    @State private var photos = PhotosModel()
    @State private var bySource = SourcesModel()
    @State private var people = PeopleModel()
    @State private var fileTypes = FileTypesModel()
    @State private var pane: Pane? = .smartScan
    @State private var confirming = false
    /// Collapsed, the sidebar keeps its icons instead of hiding.
    @AppStorage("sidebarCompact") private var compact = false

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(pane: $pane, compact: compact, onToggle: toggleSidebar)
                // Above the detail, so the handle on its edge is not covered.
                .zIndex(1)
            Group {
                switch pane {
                case .smartScan, nil:
                    SmartScanView(pane: $pane)
                case .junk(let category):
                    CategoryView(category: category, confirming: $confirming)
                case .uninstaller:
                    UninstallerView(model: uninstaller)
                case .duplicates:
                    DuplicatesView(model: duplicates)
                case .photos:
                    PhotosView(model: photos)
                case .sources:
                    SourcesView(model: bySource)
                case .people:
                    PeopleView(model: people)
                case .fileTypes:
                    FileTypesView(model: fileTypes)
                case .history:
                    HistoryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Files are moving: nothing else may start until they are done.
            .overlay {
                if activity.isRunning { ActivityOverlay().transition(.opacity) }
            }
            .animation(.easeOut(duration: 0.2), value: activity.isRunning)
        }
        .environment(activity)
        .environment(duplicates)
        // The screen that ran updates itself; the others drop results the change may have made wrong.
        .onChange(of: activity.changes) {
            if pane != .duplicates { duplicates.invalidate() }
            if pane != .photos { photos.invalidate() }
            if pane != .sources { bySource.invalidate() }
            if pane != .people { people.invalidate() }
            if pane != .fileTypes { fileTypes.invalidate() }
        }
        // Tied to the value: a change to @AppStorage does not carry withAnimation's transaction.
        .animation(Sidebar.animation, value: compact)
        .background {
            ZStack {
                TranslucentWindow()
                PaneBackground(colors: (pane ?? .smartScan).gradient)
            }
            .ignoresSafeArea()
        }
        .navigationTitle((pane ?? .smartScan).title)
        // Without a split view the toolbar title would sit over the sidebar; each screen has its own heading.
        .hidingToolbarTitle()
        // White text on the colored backgrounds in light and dark mode alike.
        .environment(\.colorScheme, .dark)
        .toolbar {
            // The brand, centered; without the glass pill macOS 26 puts behind toolbar items.
            if #available(macOS 26, *) {
                ToolbarItem(placement: .principal) { brand }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { brand }
            }
            // With no title in the toolbar, a flexible space keeps Scan Again on the right.
            if #available(macOS 26, *) {
                ToolbarSpacer(.flexible)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: rescan) {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                }
                .help(rescanHelp)
                .disabled(rescanDisabled)
            }
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming) {
            Button("Clean", role: .destructive) { Task { await model.cleanSelected() } }
        } message: {
            Text(confirmMessage)
        }
        .alert(
            activity.outcome?.title ?? "",
            isPresented: Binding(get: { activity.outcome != nil }, set: { if !$0 { activity.outcome = nil } }),
            presenting: activity.outcome
        ) { _ in
            Button("OK") {}
        } message: { outcome in
            Text(outcome.message)
        }
        .alert(
            "Cleaned",
            isPresented: Binding(get: { model.lastClean != nil }, set: { if !$0 { model.lastClean = nil } }),
            presenting: model.lastClean
        ) { _ in
            Button("OK") {}
        } message: { clean in
            Text(cleanMessage(clean))
        }
    }

    private var brand: some View {
        Text("OwnSpace")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary)
    }

    private func toggleSidebar() {
        compact.toggle()
    }

    /// The toolbar's Scan Again runs the scan of the screen that is showing.
    private func rescan() {
        switch pane {
        case .uninstaller: Task { await uninstaller.load() }
        case .duplicates: duplicates.scan()
        case .photos: photos.scan()
        case .sources: bySource.scan()
        case .people: people.scan()
        case .fileTypes: fileTypes.scan()
        case .history: break
        case .smartScan, .junk, nil: Task { await model.scan() }
        }
    }

    private var rescanDisabled: Bool {
        if activity.isRunning { return true }
        return switch pane {
        case .uninstaller: uninstaller.isLoading
        case .duplicates: !duplicates.canScan || !duplicates.hasScanned
        case .photos: !photos.canScan || !photos.hasScanned
        case .sources: !bySource.canScan || !bySource.hasScanned
        case .people: !people.canScan || !people.hasScanned
        case .fileTypes: !fileTypes.canScan || !fileTypes.hasScanned
        case .history: true
        case .smartScan, .junk, nil: model.isBusy
        }
    }

    private var rescanHelp: String {
        switch pane {
        case .uninstaller: "Reload apps"
        case .duplicates, .photos, .sources, .people, .fileTypes: "Look at the folder again"
        case .history: ""
        case .smartScan, .junk, nil: "Scan again (⌘R)"
        }
    }
    private var confirmTitle: String {
        "Clean \(model.selection.count) item\(model.selection.count == 1 ? "" : "s")?"
    }

    private var confirmMessage: String {
        let permanent = model.selectedItems.contains { $0.category.deletesPermanently }
        var text = "\(model.selectedSize.bytes) moves to the Trash, so you can still put it back."
        if permanent { text += " Items already in the Trash are deleted for good." }
        return text
    }

    private func cleanMessage(_ clean: CleanResult) -> String {
        var parts: [String] = []
        if clean.trashed > 0 { parts.append("\(clean.trashed.bytes) moved to the Trash. Empty it to get the space back.") }
        if clean.freed > 0 { parts.append("\(clean.freed.bytes) deleted.") }
        if !clean.failures.isEmpty {
            parts.append("\(clean.failures.count) could not be removed, often because an app has them open.")
        }
        return parts.isEmpty ? "Nothing changed." : parts.joined(separator: "\n")
    }
}

func openFullDiskAccess() {
    let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
}

/// A category: the illustration and total on the left, the items on the right, the round
/// Clean button centered below. Narrow windows stack the illustration above the list.
struct CategoryView: View {
    @Environment(AppModel.self) private var model
    let category: JunkCategory
    @Binding var confirming: Bool

    var body: some View {
        let items = model.result.items(in: category)
        GeometryReader { proxy in
            let wide = proxy.size.width >= 760
            VStack(spacing: 0) {
                if items.isEmpty {
                    hero(items, large: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if wide {
                    HStack(spacing: 28) {
                        hero(items, large: true)
                            .frame(width: 260)
                        list(items)
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 12)
                } else {
                    VStack(spacing: 14) {
                        hero(items, large: false)
                        list(items)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                }
                if !items.isEmpty { bottomBar(items) }
            }
        }
    }

    // Line limits, not fixedSize: text measured at a tiny width while the window sizes itself
    // once grew tall enough to push the whole window's content off screen.
    @ViewBuilder
    private func hero(_ items: [CleanupItem], large: Bool) -> some View {
        let total = Text(model.result.size(of: category).bytes)
            .font(.system(size: large ? 44 : 30, weight: .light, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText())
        if large {
            VStack(spacing: 14) {
                HeroArt(symbol: category.symbol, colors: category.gradient, size: 140)
                    .padding(.bottom, 6)
                Text(category.title).font(.title.bold())
                Text(items.isEmpty && model.hasScanned ? "Nothing to clean here." : category.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: 280)
                if model.hasScanned {
                    total
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        } else {
            HStack(spacing: 16) {
                HeroArt(symbol: category.symbol, colors: category.gradient, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(category.title).font(.title2.bold())
                    Text(category.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                total
            }
        }
    }

    private func list(_ items: [CleanupItem]) -> some View {
        List(items) { item in
            ItemRow(item: item)
                .listRowBackground(Color.clear)
        }
        .scrollContentBackground(.hidden)
        .glassCard(cornerRadius: 20)
    }

    private func bottomBar(_ items: [CleanupItem]) -> some View {
        let allSelected = items.allSatisfy { model.selection.contains($0.url) }
        return ZStack {
            HStack {
                Button(allSelected ? "Deselect All" : "Select All") {
                    model.selectAll(in: category, !allSelected)
                }
                .glassButton()
                Spacer()
                Text(model.selection.isEmpty ? "Nothing selected" : "\(model.selectedSize.bytes) selected")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            RoundActionButton(title: "Clean", busy: model.isBusy, enabled: !model.selection.isEmpty) {
                confirming = true
            }
            .keyboardShortcut(.delete, modifiers: .command)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 6)
        .animation(.smooth, value: model.selection)
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanupItem

    var body: some View {
        let selected = model.selection.contains(item.url)
        Button {
            model.toggle(item)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(1)
                    Text(item.url.deletingLastPathComponent().path(percentEncoded: false))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text(item.size.bytes)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
    }
}
