import AppKit
import OwnSpaceCore
import SwiftUI

/// What the sidebar can show.
enum Pane: Hashable {
    case smartScan
    case junk(JunkCategory)
    case uninstaller

    var title: String {
        switch self {
        case .smartScan: "Smart Scan"
        case .junk(let category): category.title
        case .uninstaller: "Uninstaller"
        }
    }

    var gradient: [Color] {
        switch self {
        case .smartScan: Palette.smartScan
        case .junk(let category): category.gradient
        case .uninstaller: Palette.uninstaller
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var uninstaller = UninstallerModel()
    @State private var pane: Pane? = .smartScan
    @State private var confirming = false
    /// Collapsed, the sidebar keeps its icons instead of hiding.
    @AppStorage("sidebarCompact") private var compact = false
    @State private var visibility: NavigationSplitViewVisibility = .all
    /// The window restores a narrow sidebar as hidden at launch; that is not the user clicking.
    @State private var launched = false

    private static let cleanup: [JunkCategory] = [.userCaches, .logs, .trash]
    private static let developer: [JunkCategory] = [.xcode, .simulators, .packageCaches]

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            List(selection: $pane) {
                row(title: "Smart Scan", symbol: "sparkles", tint: Palette.smartScan[0],
                    size: model.hasScanned ? model.size(of: AppModel.smartCategories).bytes : nil)
                    .tag(Pane.smartScan)
                section("Cleanup", Self.cleanup)
                section("Developer", Self.developer)
                Section {
                    row(title: "Uninstaller", symbol: UninstallerView.symbol, tint: Palette.uninstaller[0], size: nil)
                        .tag(Pane.uninstaller)
                } header: {
                    if !compact { Text("Applications") }
                }
            }
            .scrollContentBackground(.hidden)
            // The system button no longer fits beside the window controls once the sidebar is icons only.
            .toolbar(removing: compact ? .sidebarToggle : nil)
            .navigationSplitViewColumnWidth(min: compact ? 64 : 220, ideal: compact ? 64 : 230, max: compact ? 64 : 300)
        } detail: {
            switch pane {
            case .smartScan, nil:
                SmartScanView(pane: $pane)
            case .junk(let category):
                CategoryView(category: category, confirming: $confirming)
            case .uninstaller:
                UninstallerView(model: uninstaller)
            }
        }
        .background {
            ZStack {
                TranslucentWindow()
                PaneBackground(colors: (pane ?? .smartScan).gradient)
            }
            .ignoresSafeArea()
        }
        .navigationTitle((pane ?? .smartScan).title)
        // White text on the colored backgrounds in light and dark mode alike.
        .environment(\.colorScheme, .dark)
        // The sidebar button and ⌃⌘S would hide the sidebar; switch between icons and full width instead.
        .onChange(of: visibility) { _, newValue in
            guard newValue == .detailOnly else { return }
            visibility = .all
            guard launched else { return }
            withAnimation(.smooth) { compact.toggle() }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            launched = true
        }
        .toolbar {
            if compact {
                ToolbarItem(placement: .navigation) {
                    Button {
                        withAnimation(.smooth) { compact = false }
                    } label: {
                        Label("Show Sidebar Titles", systemImage: "sidebar.left")
                    }
                    .help("Expand sidebar (⌃⌘S)")
                }
            }
            ToolbarItem {
                Button {
                    Task {
                        if pane == .uninstaller { await uninstaller.load() } else { await model.scan() }
                    }
                } label: {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                }
                .help(pane == .uninstaller ? "Reload apps" : "Scan again (⌘R)")
                .disabled(model.isBusy || uninstaller.isLoading)
            }
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming) {
            Button("Clean", role: .destructive) { Task { await model.cleanSelected() } }
        } message: {
            Text(confirmMessage)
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

    private func section(_ title: String, _ categories: [JunkCategory]) -> some View {
        Section {
            ForEach(categories) { category in
                row(title: category.title, symbol: category.symbol, tint: category.tint,
                    size: model.hasScanned ? model.result.size(of: category).bytes : nil)
                    .tag(Pane.junk(category))
            }
        } header: {
            if !compact { Text(title) }
        }
    }

    private func row(title: String, symbol: String, tint: Color, size: String?) -> some View {
        HStack(spacing: 10) {
            SymbolTile(symbol: symbol, tint: tint, size: 22)
            if !compact {
                Text(title)
                Spacer()
                if let size {
                    Text(size)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
        .padding(.vertical, 2)
        .help(compact ? [title, size].compactMap { $0 }.joined(separator: " · ") : "")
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
