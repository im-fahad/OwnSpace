import OwnSpaceCore
import SwiftUI

/// The home screen: what can be cleaned and how full the disk is, three summary cards, the largest
/// items, and one round button that cleans everything safe at once.
struct SmartScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(ActivityModel.self) private var activity
    @Binding var pane: Pane?
    @State private var confirming = false

    var body: some View {
        // The largest layout that fits: a short window leaves out the list, then shrinks the artwork.
        ViewThatFits(in: .vertical) {
            if !largest.isEmpty { content(artSize: 72, showsLargest: true) }
            content(artSize: 72, showsLargest: false)
            content(artSize: 48, showsLargest: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .whiteText()
        .confirmationDialog(
            "Clean \(model.smartSize.bytes)?",
            isPresented: $confirming
        ) {
            Button("Clean", role: .destructive) { Task { await model.cleanSmart(recordingIn: activity) } }
            Button("Review First") { pane = .junk(.userCaches) }
        } message: {
            Text(confirmMessage)
        }
    }

    private func content(artSize: CGFloat, showsLargest: Bool) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Text(headline)
                    .font(.system(size: 28, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("Caches, logs and developer leftovers that apps make again. Everything goes to the Trash first, and History can put it back.")
                    .font(.callout)
                    .foregroundStyle(.quiet)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 460)
                if let disk = model.disk {
                    DiskBar(disk: disk, cleanable: model.hasScanned ? model.smartSize : 0)
                        .frame(maxWidth: 420)
                        .padding(.top, 8)
                }
            }
            .padding(.top, 16)

            Spacer(minLength: 12)

            HStack(alignment: .top, spacing: 18) {
                card(
                    title: "Cleanup", symbol: "internaldrive", colors: JunkCategory.userCaches.gradient,
                    caption: "App caches and old logs", empty: "Nothing to clean",
                    categories: [.userCaches, .logs], target: .junk(.userCaches), artSize: artSize
                )
                card(
                    title: "Developer", symbol: "hammer", colors: JunkCategory.xcode.gradient,
                    caption: "Xcode, simulators, packages", empty: "Nothing to clean",
                    categories: [.xcode, .simulators, .packageCaches], target: .junk(developerTarget), artSize: artSize
                )
                card(
                    title: "Trash", symbol: "trash", colors: JunkCategory.trash.gradient,
                    caption: "Files you threw away", empty: "Empty",
                    categories: [.trash], target: .junk(.trash), artSize: artSize
                )
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 12)

            if showsLargest {
                largestCard
                    .padding(.horizontal, 24)
                Spacer(minLength: 12)
            }

            VStack(spacing: 4) {
                RoundActionButton(
                    title: "Clean",
                    busy: model.isBusy,
                    enabled: model.hasScanned && !model.smartItems.isEmpty
                ) {
                    confirming = true
                }
                reviewLink
                    .font(.caption)
                    .foregroundStyle(.quiet)
                    .monospacedDigit()
            }
            .padding(.bottom, 12)
        }
    }

    private var headline: String {
        if !model.hasScanned { return "Looking through your Mac…" }
        if model.smartSize > 0 { return "\(model.smartSize.bytes) can be cleaned" }
        return model.reviewSize > 0 ? "\(model.reviewSize.bytes) needs a look" : "Nothing to clean right now"
    }

    /// What the button leaves: with the headline, it adds up to the cards.
    @ViewBuilder
    private var reviewLink: some View {
        if model.hasScanned, model.reviewSize > 0 {
            Button {
                pane = .junk(model.mostToReview ?? .userCaches)
            } label: {
                Text(model.smartSize > 0 ? "\(model.reviewSize.bytes) more to review" : "Review it").underline()
            }
            .buttonStyle(.plain)
            .help("Caches of open apps and other items Smart Scan leaves for you to check")
        } else {
            Text(" ")
        }
    }

    /// The developer category with the most in it, so Review never opens an empty screen.
    private var developerTarget: JunkCategory {
        [JunkCategory.xcode, .simulators, .packageCaches].max { model.result.size(of: $0) < model.result.size(of: $1) } ?? .xcode
    }

    // MARK: Largest items

    /// The four largest items the button takes.
    private var largest: [CleanupItem] { model.hasScanned ? Array(model.smartItems.prefix(4)) : [] }

    private var largestCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Largest items to clean")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.quiet)
                .padding(.leading, 8)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 2) {
                ForEach(largest) { item in
                    LargestRow(item: item) { pane = .junk(item.category) }
                }
            }
        }
        .padding(12)
        .glassCard(cornerRadius: 16)
        .frame(maxWidth: 666)
    }

    private var confirmMessage: String {
        var text = "App caches, logs more than a week old, Xcode build files, simulator caches and package caches "
            + "move to the Trash. You can put them back from History."
        let review = model.reviewCount
        if review > 0 {
            text += " \(review) \(review == 1 ? "item that needs" : "items that need") a look, such as caches of open apps "
                + "or Xcode archives, \(review == 1 ? "stays" : "stay") until you tick \(review == 1 ? "it" : "them") yourself."
        }
        return text + " The Trash itself is left alone."
    }

    private func card(
        title: String, symbol: String, colors: [Color], caption: String, empty: String,
        categories: [JunkCategory], target: Pane, artSize: CGFloat
    ) -> some View {
        let value = model.size(of: categories)
        // A folder that can't be read counts as zero bytes, which would pass for empty.
        let needsAccess = categories.contains { model.result.needsAccess($0) }
        return VStack(spacing: 8) {
            HeroArt(symbol: symbol, colors: colors, size: artSize)
                .padding(.bottom, 4)
            Text(title)
                .font(.headline)
            Text(needsAccess && value > 0 ? "Some folders need Full Disk Access" : caption)
                .font(.caption)
                .foregroundStyle(.quiet)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Group {
                if !model.hasScanned || value > 0 {
                    Text(model.hasScanned ? value.bytes : "—")
                        .font(.system(size: 30, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                } else {
                    Text(needsAccess ? "Needs access" : empty)
                        .font(.title3)
                        .foregroundStyle(.quiet)
                }
            }
            // One height for number and text, so the cards' buttons line up.
            .frame(height: 38)
            if needsAccess && value == 0 {
                Button("Allow Access", action: openFullDiskAccess)
                    .glassButton()
                    .controlSize(.small)
                    .help("Opens Full Disk Access in System Settings")
            } else {
                Button("Review") { pane = target }
                    .glassButton()
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: 210)
    }
}

/// One of the largest items: where it belongs, its name and its size. A click opens its category.
private struct LargestRow: View {
    let item: CleanupItem
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                SymbolTile(symbol: item.category.symbol, tint: item.category.tint, size: 22)
                Text(item.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text(item.size.bytes)
                    .foregroundStyle(.quiet)
                    .monospacedDigit()
                    .fixedSize()
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(.white.opacity(hovering ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("\(item.category.title): \(item.url.path(percentEncoded: false))")
    }
}

/// How full the disk is, with the part that cleaning gives back picked out at the end of it.
private struct DiskBar: View {
    let disk: DiskSpace
    let cleanable: Int64

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let used = proxy.size.width * disk.fraction(disk.used)
                // At least a sliver, so a small amount still shows.
                let clean = cleanable > 0 ? min(max(proxy.size.width * disk.fraction(cleanable), 4), used) : 0
                HStack(spacing: 0) {
                    Rectangle().fill(.white.opacity(0.6)).frame(width: used - clean)
                    Rectangle().fill(Palette.cleanable).frame(width: clean)
                    Spacer(minLength: 0)
                }
                .background(.white.opacity(0.16))
                .clipShape(Capsule())
                .animation(.smooth, value: cleanable)
            }
            .frame(height: 8)
            HStack(spacing: 6) {
                Text("\(disk.name): \(disk.free.bytes) free of \(disk.total.bytes)")
                    .lineLimit(1)
                Spacer(minLength: 8)
                if cleanable > 0 {
                    Circle().fill(Palette.cleanable).frame(width: 7, height: 7)
                    Text("Can be cleaned")
                }
            }
            .font(.caption)
            .foregroundStyle(.quiet)
            .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(disk.name): \(disk.free.bytes) free of \(disk.total.bytes), \(cleanable.bytes) can be cleaned")
    }
}
