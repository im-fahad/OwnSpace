import OwnSpaceCore
import SwiftUI

/// The sidebar. Collapsing narrows it to its icons; the width animates and the titles fade, so
/// rows keep their size and place. It is drawn here rather than by NavigationSplitView, whose
/// column width jumps instead of animating.
struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var pane: Pane?
    let compact: Bool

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
                    size: model.hasScanned ? model.size(of: AppModel.smartCategories).bytes : nil)
                section("Cleanup", Self.cleanup)
                section("Developer", Self.developer)
                header("Applications")
                row(.uninstaller, title: "Uninstaller", symbol: UninstallerView.symbol, tint: Palette.uninstaller[0], size: nil)
            }
            .padding(.horizontal, Self.rowInset)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .frame(width: compact ? Self.compactWidth : Self.fullWidth)
        .clipped()
        .background(Color.black.opacity(0.14).ignoresSafeArea())
    }

    @ViewBuilder
    private func section(_ title: String, _ categories: [JunkCategory]) -> some View {
        header(title)
        ForEach(categories) { category in
            row(.junk(category), title: category.title, symbol: category.symbol, tint: category.tint,
                size: model.hasScanned ? model.result.size(of: category).bytes : nil)
        }
    }

    /// Fades out when collapsed but keeps its height, so the icons below stay put.
    private func header(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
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
                Spacer(minLength: 8)
                if let size {
                    Text(size)
                        .font(.callout)
                        .foregroundStyle(.secondary)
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
                        .fill(.white.opacity(0.16))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(compact ? [title, size].compactMap { $0 }.joined(separator: " · ") : "")
    }
}
