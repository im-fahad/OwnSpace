import OwnSpaceCore
import SwiftUI

/// The home screen: three summary cards and one round button that cleans everything safe at once.
struct SmartScanView: View {
    @Environment(AppModel.self) private var model
    @Binding var pane: Pane?
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Text(model.hasScanned ? "Here's what OwnSpace found." : "Looking through your Mac…")
                    .font(.system(size: 26, weight: .bold))
                Text("Caches, logs and developer leftovers that are safe to clear. Everything goes to the Trash first.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 460)
            }
            .padding(.top, 28)

            Spacer(minLength: 16)

            HStack(alignment: .top, spacing: 18) {
                card(
                    title: "Cleanup", symbol: "internaldrive", colors: JunkCategory.userCaches.gradient,
                    caption: "App caches and old logs",
                    value: model.size(of: [.userCaches, .logs]), target: .junk(.userCaches)
                )
                card(
                    title: "Developer", symbol: "hammer", colors: JunkCategory.xcode.gradient,
                    caption: "Xcode, simulators, packages",
                    value: model.size(of: [.xcode, .simulators, .packageCaches]), target: .junk(.xcode)
                )
                card(
                    title: "Trash", symbol: "trash", colors: JunkCategory.trash.gradient,
                    caption: "Waiting to be emptied",
                    value: model.result.size(of: .trash), target: .junk(.trash)
                )
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 16)

            if !model.result.unreadable.isEmpty {
                Button("Some folders need Full Disk Access", action: openFullDiskAccess)
                    .buttonStyle(.link)
                    .font(.caption)
                    .padding(.bottom, 4)
            }

            VStack(spacing: 4) {
                RoundActionButton(
                    title: "Clean",
                    busy: model.isBusy,
                    enabled: model.hasScanned && !model.smartItems.isEmpty
                ) {
                    confirming = true
                }
                Text(model.hasScanned ? "\(model.size(of: AppModel.smartCategories).bytes) to clean" : " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog(
            "Clean \(model.size(of: AppModel.smartCategories).bytes)?",
            isPresented: $confirming
        ) {
            Button("Clean", role: .destructive) { Task { await model.cleanSmart() } }
            Button("Review First") { pane = .junk(.userCaches) }
        } message: {
            Text("App caches, logs, Xcode leftovers, simulator caches and package caches move to the Trash. "
                + "The Trash itself is left alone. Quit apps first for the cleanest result.")
        }
    }

    private func card(
        title: String, symbol: String, colors: [Color], caption: String, value: Int64, target: Pane
    ) -> some View {
        VStack(spacing: 10) {
            HeroArt(symbol: symbol, colors: colors, size: 92)
                .padding(.bottom, 6)
            Label(title, systemImage: model.hasScanned ? "checkmark.circle.fill" : "circle.dotted")
                .font(.headline)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(height: 30, alignment: .top)
            Text(model.hasScanned ? value.bytes : "—")
                .font(.system(size: 32, weight: .light, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Button("Review Details…") { pane = target }
                .glassButton()
                .controlSize(.small)
        }
        .padding(16)
        .frame(maxWidth: 210)
    }
}
