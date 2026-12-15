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
    /// The category whose ticked items are waiting for Clean to be confirmed.
    @State private var confirming: JunkCategory?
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
            // Undo in History may have put cleaned caches back.
            if !model.isBusy { Task { await model.scan() } }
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
        .confirmationDialog(
            confirming.map(confirmTitle) ?? "",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            presenting: confirming
        ) { category in
            Button(category.deletesPermanently ? "Delete" : "Clean", role: .destructive) {
                Task { await model.cleanSelected(in: category, recordingIn: activity) }
            }
        } message: { category in
            Text(confirmMessage(category))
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
    private func confirmTitle(_ category: JunkCategory) -> String {
        let count = model.selectedItems(in: category).count
        let items = "\(count) item\(count == 1 ? "" : "s")"
        return category.deletesPermanently ? "Delete \(items) for good?" : "Clean \(items)?"
    }

    private func confirmMessage(_ category: JunkCategory) -> String {
        let items = model.selectedItems(in: category)
        let size = model.selectedSize(in: category).bytes
        if category.deletesPermanently {
            return "\(size) that is already in the Trash is deleted. This can't be undone."
        }
        var text = "\(size) moves to the Trash. You can put it back from History until you empty the Trash."
        let flagged = items.filter { $0.caution != nil }.count
        if flagged > 0 {
            text += " \(flagged) of them \(flagged == 1 ? "has" : "have") a warning. Check \(flagged == 1 ? "it" : "them") before you go on."
        }
        return text
    }

    private func cleanMessage(_ clean: CleanResult) -> String {
        var parts: [String] = []
        if clean.trashed > 0 {
            parts.append("\(clean.trashed.bytes) moved to the Trash. Empty it to get the space back, or put it back from History.")
        }
        if clean.freed > 0 { parts.append("\(clean.freed.bytes) deleted.") }
        if !clean.skipped.isEmpty {
            let names = clean.skipped.prefix(3).map(\.name).joined(separator: ", ")
            parts.append("\(clean.skipped.count) left alone because \(clean.skipped.count == 1 ? "its app" : "their apps") opened since the scan: \(names).")
        }
        if !clean.failures.isEmpty {
            let reasons = clean.failures.prefix(3).map { "\($0.url.lastPathComponent): \($0.message)" }
            parts.append("\(clean.failures.count) could not be removed. " + reasons.joined(separator: " "))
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
    @Binding var confirming: JunkCategory?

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
        .whiteText()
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
                Text(heroDetail(items))
                    .font(.callout)
                    .foregroundStyle(.quiet)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: 280)
                if !model.hasScanned {
                    ProgressView().controlSize(.small)
                } else if !items.isEmpty {
                    total
                }
                if model.result.needsAccess(category) {
                    Button("Allow Access", action: openFullDiskAccess)
                        .glassButton()
                        .help("Opens Full Disk Access in System Settings")
                }
            }
        } else {
            HStack(spacing: 16) {
                HeroArt(symbol: category.symbol, colors: category.gradient, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(category.title).font(.title2.bold())
                    Text(category.detail).font(.caption).foregroundStyle(.quiet).lineLimit(2)
                }
                Spacer(minLength: 8)
                total
            }
        }
    }

    private func heroDetail(_ items: [CleanupItem]) -> String {
        guard model.hasScanned, items.isEmpty else { return category.detail }
        return model.result.needsAccess(category)
            ? "OwnSpace can't look in here until you allow Full Disk Access in System Settings."
            : "Nothing to clean here."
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
        // Select All ticks only items without a warning, so it counts as done once those are ticked.
        let safe = items.filter { $0.caution == nil }
        let selected = model.selectedItems(in: category)
        let allSelected = safe.isEmpty ? !selected.isEmpty : safe.allSatisfy { model.selection.contains($0.url) }
        return ZStack {
            HStack {
                Button(allSelected ? "Deselect All" : "Select All") {
                    model.selectAll(in: category, !allSelected)
                }
                .glassButton()
                .disabled(safe.isEmpty && selected.isEmpty)
                .help("Items with a warning are left for you to tick one by one.")
                Spacer()
                Text(selected.isEmpty ? "Nothing selected" : "\(model.selectedSize(in: category).bytes) selected")
                    .font(.callout)
                    .foregroundStyle(.quiet)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            RoundActionButton(title: "Clean", busy: model.isBusy, enabled: !selected.isEmpty) {
                confirming = category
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
                    .foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.faint))
                    .contentTransition(.symbolEffect(.replace))
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).lineLimit(1)
                    Text(item.url.deletingLastPathComponent().path(percentEncoded: false))
                        .font(.caption)
                        .foregroundStyle(.quiet)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let note = item.note {
                        Label(note, systemImage: "checkmark.shield")
                            .font(.caption)
                            .foregroundStyle(.quiet)
                            .lineLimit(1)
                    }
                    if let caution = item.caution {
                        Label(caution.message, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .lineLimit(2)
                            .help(caution.message)
                    }
                }
                Spacer()
                Text(item.size.bytes)
                    .monospacedDigit()
                    .foregroundStyle(.quiet)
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
