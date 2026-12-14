import OwnSpaceOrganizer
import SwiftUI

struct SourcesView: View {
    @Bindable var model: SourcesModel
    @Environment(ActivityModel.self) private var activity
    @State private var confirming = false

    static let symbol = "iphone.and.arrow.forward"

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(
                symbol: Self.symbol, colors: Palette.sources, title: "By Source",
                subtitle: "Files photos and files by where they came from: the phone or camera that took them, WhatsApp, Facebook, Telegram, AirDrop, a screenshot or a download."
            ) {
                if model.hasScanned { HeaderFigure(value: model.items.count.formatted(), caption: "files read") }
            }
            HStack(spacing: 14) {
                settings
                PlanCard(
                    groups: model.planGroups, kind: model.kind, destination: model.destination,
                    busy: activity.isRunning, apply: { confirming = true }
                ) {
                    emptyState
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .confirmationDialog(ConfirmText.title(model.plan, kind: model.kind), isPresented: $confirming) {
            Button(model.kind == .copy ? "Copy" : "Move") { Task { await apply() } }
        } message: {
            Text(ConfirmText.message(kind: model.kind, destination: model.destination))
        }
    }

    private var settings: some View {
        SettingsColumn {
            SettingGroup("Folder") {
                FolderField(url: $model.folder, placeholder: "Choose a folder…", message: "Choose a folder of photos or files")
                Picker("Files", selection: $model.scope) {
                    ForEach(SourcesModel.Scope.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Toggle("Include subfolders", isOn: $model.includeSubfolders)
                if let problem = model.folderProblem { WarningLabel(problem) }
            }

            SettingGroup("Sources") {
                if model.found.isEmpty {
                    Text("Each phone or camera gets a folder, and so do WhatsApp, Facebook, Messenger, Telegram, Screenshots, AirDrop and Downloaded. Read a folder to see what is in it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.found) { found in
                        Toggle(isOn: Binding(get: { model.isIncluded(found) }, set: { model.setIncluded($0, found) })) {
                            HStack(spacing: 8) {
                                Image(systemName: found.source.symbol).frame(width: 18)
                                Text(found.id).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text(found.count.formatted()).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    Text("Files of the sources you leave unticked stay where they are.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            SettingGroup("Put them") {
                KindPicker(kind: $model.kind)
                Toggle("Put videos in their own folder", isOn: $model.videosSeparately)
                FolderField(
                    url: $model.customDestination, placeholder: "In the same folder",
                    message: "Choose where the new folders go", clearable: true
                )
            }

            ScanControl(
                title: model.hasScanned ? "Read Again" : "Read Files", symbol: "magnifyingglass",
                isScanning: model.scanner.isRunning, progressText: model.scanner.text, progressValue: model.scanner.value,
                enabled: model.canScan, start: { model.scan() }, stop: { model.stop() }
            )
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.scanner.isRunning {
            EmptyState(symbol: "magnifyingglass", title: "Reading files…", message: model.scanner.text)
        } else if model.hasScanned {
            if model.items.isEmpty {
                EmptyState(
                    symbol: "doc", title: "Nothing to read here",
                    message: model.scope == .media
                        ? "This folder has no photos or videos. Choose All files to sort other files too."
                        : "This folder has no files OwnSpace can sort."
                )
            } else {
                EmptyState(
                    symbol: "checkmark.seal", title: "Everything is in place",
                    message: "Every file of the sources you ticked already sits in the folder for where it came from."
                )
            }
        } else {
            EmptyState(
                symbol: "folder.badge.plus", title: "Choose a folder",
                message: "OwnSpace reads where each file came from, from the photo itself, its name and what macOS noted when it arrived, and shows where every file would go. Nothing moves until you confirm."
            )
        }
    }

    private func apply() async {
        let title = "\(model.kind == .copy ? "Copied" : "Sorted") \(model.folder?.lastPathComponent ?? "a folder") by source"
        if let report = await activity.run(model.plan, title: title) { model.applied(report) }
    }
}

extension FileSource {
    /// The symbol next to the source in the list.
    var symbol: String {
        switch self {
        case .camera(let name): name.localizedCaseInsensitiveContains("iPhone") || name.localizedCaseInsensitiveContains("iPad") ? "iphone" : "camera"
        case .app("Mail"), .app("Outlook"): "envelope"
        case .app("Facebook"), .app("Instagram"), .app("TikTok"), .app("X (Twitter)"), .app("Pinterest"), .app("Reddit"): "globe"
        case .app: "bubble.left.and.bubble.right"
        case .screenshot: "camera.viewfinder"
        case .screenRecording: "record.circle"
        case .airDrop: "dot.radiowaves.left.and.right"
        case .downloaded: "arrow.down.circle"
        case .unknown: "questionmark.folder"
        }
    }
}
