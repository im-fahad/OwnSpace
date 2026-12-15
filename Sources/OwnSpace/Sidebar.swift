import OwnSpaceCore
import SwiftUI

/// The sidebar. Collapsing narrows it to its icons; the width animates and the titles fade, so
/// rows keep their size and place. It is drawn here rather than by NavigationSplitView, whose
/// column width jumps instead of animating.
struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(DuplicatesModel.self) private var duplicates
    @Binding var pane: Pane?
    let compact: Bool
    let onToggle: () -> Void
    @State private var hovering = false

    static let animation = Animation.smooth(duration: 0.3)
    static let fullWidth: CGFloat = 240
    /// Wide enough for the window's close, minimize and zoom buttons.
    static let compactWidth: CGFloat = 80
    private static let rowInset: CGFloat = 10
    private static let cleanup: [JunkCategory] = [.userCaches, .logs, .trash]
    private static let developer: [JunkCategory] = [.xcode, .simulators, .packageCaches]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                row(.smartScan, title: "Smart Scan", symbol: "sparkles", tint: Palette.smartScan[0],
                    size: model.hasScanned && model.smartSize > 0 ? model.smartSize.bytes : nil)
                section("Cleanup", Self.cleanup)
                section("Developer", Self.developer)
                header("Applications")
                row(.uninstaller, title: "Uninstaller", symbol: UninstallerView.symbol, tint: Palette.uninstaller[0], size: nil)
                header("Files")
                row(.duplicates, title: "Duplicates", symbol: DuplicatesView.symbol, tint: Palette.duplicates[0],
                    size: duplicates.reclaimable > 0 ? duplicates.reclaimable.bytes : nil)
                header("Organize")
                row(.photos, title: "Photos by Date", symbol: PhotosView.symbol, tint: Palette.photos[0], size: nil)
                row(.sources, title: "By Source", symbol: SourcesView.symbol, tint: Palette.sources[0], size: nil)
                row(.people, title: "People", symbol: PeopleView.symbol, tint: Palette.people[0], size: nil)
                row(.fileTypes, title: "File Types", symbol: FileTypesView.symbol, tint: Palette.fileTypes[0], size: nil)
                header("Activity")
                row(.history, title: "History", symbol: HistoryView.symbol, tint: Palette.history[0], size: nil)
            }
            .padding(.horizontal, Self.rowInset)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .whiteText()
        .frame(width: compact ? Self.compactWidth : Self.fullWidth)
        .clipped()
        .background(Color.black.opacity(0.14).ignoresSafeArea())
        // A faint edge line while the pointer is over the sidebar, with the handle on it.
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(.white.opacity(hovering ? 0.18 : 0))
                .frame(width: 1)
                .ignoresSafeArea()
        }
        .overlay(alignment: .trailing) {
            SidebarHandle(compact: compact, visible: hovering, action: onToggle)
                .offset(x: SidebarHandle.size / 2)
        }
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.18)) { hovering = inside }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ categories: [JunkCategory]) -> some View {
        header(title)
        ForEach(categories) { category in
            row(.junk(category), title: category.title, symbol: category.symbol, tint: category.tint,
                size: model.hasScanned ? sizeLabel(category) : nil)
        }
    }

    /// Nothing when there is nothing to clean, so the empty categories stay quiet.
    private func sizeLabel(_ category: JunkCategory) -> String? {
        let size = model.result.size(of: category)
        if size > 0 { return size.bytes }
        return model.result.needsAccess(category) ? "Needs access" : nil
    }

    /// Fades out when collapsed but keeps its height, so the icons below stay put.
    private func header(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.quiet)
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 6)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .opacity(compact ? 0 : 1)
    }

    private func row(_ target: Pane, title: String, symbol: String, tint: Color, size: String?) -> some View {
        let selected = pane == target
        let innerFull = Self.fullWidth - Self.rowInset * 2
        let innerCompact = Self.compactWidth - Self.rowInset * 2
        // Collapsed, the 22pt icon sits centered in the narrow row.
        let iconLead = compact ? (innerCompact - 22) / 2 : 8
        return Button {
            pane = target
        } label: {
            HStack(spacing: 10) {
                SymbolTile(symbol: symbol, tint: tint, size: 22)
                Text(title)
                    .lineLimit(1)
                    .fixedSize()
                    .opacity(compact ? 0 : 1)
                Spacer(minLength: 0)
                if let size {
                    Text(size)
                        .font(.subheadline)
                        // The selected row is lighter, so its size needs the full white.
                        .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.quiet))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .opacity(compact ? 0 : 1)
                }
            }
            .padding(.leading, iconLead)
            .padding(.trailing, 8)
            // Laid out at full width always and clipped, so nothing reflows while the width animates.
            .frame(width: innerFull, height: 32, alignment: .leading)
            .frame(width: compact ? innerCompact : innerFull, alignment: .leading)
            .clipped()
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.white.opacity(0.12))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(compact ? [title, size].compactMap { $0 }.joined(separator: " · ") : "")
    }
}

/// The round chevron on the sidebar's edge: it fades in on hover and points the way the sidebar will go.
struct SidebarHandle: View {
    static let size: CGFloat = 26
    let compact: Bool
    let visible: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
                .rotationEffect(.degrees(compact ? 180 : 0))
                .frame(width: Self.size, height: Self.size)
                .glassCard(cornerRadius: Self.size / 2, interactive: true)
                .scaleEffect(hovering ? 1.12 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // Hovering the half that sticks out past the sidebar keeps it shown.
        .opacity(visible || hovering ? 1 : 0)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .help(compact ? "Expand sidebar (⌃⌘S)" : "Collapse sidebar (⌃⌘S)")
        .accessibilityLabel(compact ? "Expand sidebar" : "Collapse sidebar")
    }
}
