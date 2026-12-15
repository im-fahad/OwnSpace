import AppKit
import OwnSpaceCore
import SwiftUI
import UniformTypeIdentifiers

struct UninstallerView: View {
    @Bindable var model: UninstallerModel
    @State private var confirming = false
    @State private var dropRefused = false

    static let tint = Color.indigo
    static let symbol = "xmark.app"

    var body: some View {
        VStack(spacing: 12) {
            header
            HStack(spacing: 14) {
                appList
                    .frame(width: 290)
                detail
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .task { if !model.hasLoaded { await model.load() } }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            let ok = model.select(droppedURL: url)
            dropRefused = !ok
            return ok
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming) {
            Button("Uninstall", role: .destructive) { Task { await model.uninstall() } }
        } message: {
            Text("They move to the Trash, so you can still put them back.")
        }
        .alert(
            "Uninstalled",
            isPresented: Binding(get: { model.lastResult != nil }, set: { if !$0 { model.lastResult = nil } }),
            presenting: model.lastResult
        ) { _ in
            Button("OK") {}
        } message: { last in
            Text(resultMessage(last.app, last.result))
        }
        .alert("OwnSpace can't remove that", isPresented: $dropRefused) {
            Button("OK") {}
        } message: {
            Text("Drop an app from an Applications folder. Apple's own apps are left alone.")
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            HeroArt(symbol: Self.symbol, colors: Palette.uninstaller, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text("Uninstaller").font(.title2.bold()).foregroundStyle(.white)
                Text("Remove apps along with the settings, caches and support files they leave behind.")
                    .foregroundStyle(.quiet)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(model.apps.count)")
                    .font(.system(.title, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("apps").font(.caption).foregroundStyle(.quiet)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
    }

    // MARK: App list

    private var appList: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.quiet)
                TextField("Search apps", text: $model.query)
                    .textFieldStyle(.plain)
                Picker("Sort", selection: $model.sort) {
                    ForEach(UninstallerModel.Sort.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassCard(cornerRadius: 14)

            if model.isLoading && !model.hasLoaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.visibleApps, selection: $model.selected) { app in
                    AppRow(app: app, size: model.sizes[app.url])
                        .tag(app.url)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .padding(8)
        .glassCard(cornerRadius: 20)
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        Group {
            if let app = model.selectedApp {
                selectedDetail(app)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 36, weight: .light))
                    Text("Pick an app, or drop one here")
                        .font(.title3.weight(.semibold))
                }
                .foregroundStyle(.quiet)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .glassCard(cornerRadius: 20)
    }

    private func selectedDetail(_ app: InstalledApp) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable()
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name).font(.title3.bold()).lineLimit(1)
                    Text([app.version.map { "Version \($0)" }, app.bundleID].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.quiet)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Text(model.chosenSize.bytes)
                    .font(.system(.title2, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .padding(16)

            List {
                Section("App") {
                    CheckRow(
                        on: $model.removeApp,
                        icon: NSWorkspace.shared.icon(forFile: app.url.path),
                        title: app.url.lastPathComponent,
                        subtitle: app.url.deletingLastPathComponent().path(percentEncoded: false),
                        size: model.sizes[app.url]
                    )
                }
                Section {
                    if model.isLoadingLeftovers {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                    } else if !model.leftovers.contains(where: \.certain) {
                        Text("No leftovers found").foregroundStyle(.quiet)
                    }
                    ForEach(model.leftovers.filter(\.certain)) { leftoverRow($0) }
                } header: {
                    Text("Leftovers in your Library")
                }
                let possible = model.leftovers.filter { !$0.certain }
                if !possible.isEmpty {
                    Section {
                        ForEach(possible) { leftoverRow($0) }
                    } header: {
                        Text("Possibly related")
                    } footer: {
                        Text("Named after the app or its maker, so they may be shared with its other apps. Check before removing.")
                            .font(.caption)
                            .foregroundStyle(.quiet)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .scrollBarInsideCard()
            .safeAreaInset(edge: .bottom) { actionBar(app) }
        }
    }

    private func leftoverRow(_ leftover: Leftover) -> some View {
        CheckRow(
            on: Binding(
                get: { model.chosen.contains(leftover.url) },
                set: { on in
                    if on { model.chosen.insert(leftover.url) } else { model.chosen.remove(leftover.url) }
                }
            ),
            icon: NSWorkspace.shared.icon(forFile: leftover.url.path),
            title: leftover.url.lastPathComponent,
            subtitle: leftover.place,
            size: leftover.size,
            reveal: leftover.url
        )
    }

    private func actionBar(_ app: InstalledApp) -> some View {
        let running = model.runningInstances
        let nothingChosen = !model.removeApp && model.chosen.isEmpty
        return ZStack {
            HStack {
                if !running.isEmpty {
                    Label("\(app.name) is open", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .font(.callout)
                    Spacer()
                } else {
                    Spacer()
                    Text(model.chosenSize.bytes)
                        .font(.callout)
                        .foregroundStyle(.quiet)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            if running.isEmpty {
                RoundActionButton(
                    title: model.removeApp ? "Uninstall" : "Remove",
                    busy: model.isLoading,
                    enabled: !nothingChosen && !model.isLoadingLeftovers
                ) {
                    confirming = true
                }
            } else {
                RoundActionButton(title: "Quit") { running.forEach { $0.terminate() } }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var confirmTitle: String {
        let name = model.selectedApp?.name ?? "app"
        let count = model.chosen.count
        let files = "\(count) leftover\(count == 1 ? "" : "s")"
        return model.removeApp ? "Uninstall \(name) and \(files)?" : "Remove \(files) of \(name)?"
    }

    private func resultMessage(_ app: String, _ result: CleanResult) -> String {
        var parts = ["\(result.trashed.bytes) of \(app) moved to the Trash. Empty it to get the space back."]
        if !result.failures.isEmpty {
            parts.append("\(result.failures.count) item\(result.failures.count == 1 ? "" : "s") could not be moved. "
                + "Apps installed by the App Store or another user may need to be removed in Finder.")
        }
        return parts.joined(separator: "\n")
    }
}

private struct AppRow: View {
    let app: InstalledApp
    let size: Int64?

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 26, height: 26)
            Text(app.name).lineLimit(1)
            Spacer(minLength: 6)
            Text(size?.bytes ?? "…")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.quiet)
        }
        .padding(.vertical, 2)
    }
}

private struct CheckRow: View {
    @Binding var on: Bool
    let icon: NSImage
    let title: String
    let subtitle: String
    let size: Int64?
    var reveal: URL?

    var body: some View {
        Button {
            on.toggle()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? AnyShapeStyle(Color.white) : AnyShapeStyle(.faint))
                    .contentTransition(.symbolEffect(.replace))
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.quiet)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                Text(size?.bytes ?? "…")
                    .monospacedDigit()
                    .foregroundStyle(.quiet)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let reveal {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([reveal]) }
            }
        }
    }
}
