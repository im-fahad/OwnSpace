import OwnSpaceOrganizer
import SwiftUI

struct PhotosView: View {
    @Bindable var model: PhotosModel
    @Environment(ActivityModel.self) private var activity
    @State private var confirming = false

    static let symbol = "photo.stack"

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(
                symbol: Self.symbol, colors: Palette.photos, title: "Photos by Date",
                subtitle: "Files photos and videos into folders by the day they were taken, or by the camera that took them."
            ) {
                if model.hasScanned { HeaderFigure(value: model.items.count.formatted(), caption: "photos and videos") }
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
            SettingGroup("Photos") {
                FolderField(url: $model.source, placeholder: "Choose a photo folder…", message: "Choose the folder with your photos")
                Toggle("Include subfolders", isOn: $model.includeSubfolders)
                Toggle("Include videos", isOn: $model.includeVideos)
                if let problem = model.folderProblem { WarningLabel(problem) }
            }

            SettingGroup("Sort by") {
                Picker("Sort by", selection: $model.grouping) {
                    ForEach(PhotosModel.Grouping.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if model.grouping == .date {
                    Picker("Folders", selection: $model.style) {
                        ForEach(DateFolderStyle.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Use the file’s date when a photo has none", isOn: $model.fallbackToFileDate)
                    if model.hasScanned, model.withoutDate > 0 {
                        Text("\(model.withoutDate.counted("file")) \(model.withoutDate == 1 ? "has" : "have") no date taken. \(model.fallbackToFileDate ? "They use the date the file was made." : "They go into \(OrganizePlanner.unknownDateFolder).")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if model.hasScanned, model.withoutCamera > 0 {
                    Text("\(model.withoutCamera.counted("file")) \(model.withoutCamera == 1 ? "doesn’t" : "don’t") name a camera. They go into \(OrganizePlanner.unknownCameraFolder).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if model.includeVideos {
                    Toggle("Put videos in their own folder", isOn: $model.videosSeparately)
                }
            }

            SettingGroup("Put them") {
                KindPicker(kind: $model.kind)
                FolderField(
                    url: $model.customDestination, placeholder: "In the photo folder",
                    message: "Choose where the new folders go", clearable: true
                )
            }

            ScanControl(
                title: model.hasScanned ? "Read Again" : "Read Photos", symbol: "photo.on.rectangle.angled",
                isScanning: model.scanner.isRunning, progressText: model.scanner.text, progressValue: model.scanner.value,
                enabled: model.canScan, start: { model.scan() }, stop: { model.stop() }
            )
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.scanner.isRunning {
            EmptyState(symbol: "photo.on.rectangle.angled", title: "Reading photos…", message: model.scanner.text)
        } else if model.hasScanned {
            if model.items.isEmpty {
                EmptyState(symbol: "photo", title: "No photos here", message: "This folder has no photos or videos OwnSpace can read.")
            } else {
                EmptyState(
                    symbol: "checkmark.seal", title: "Everything is in place",
                    message: "Each of the \(model.items.count.counted("file")) already sits in the folder it would go to."
                )
            }
        } else {
            EmptyState(
                symbol: "folder.badge.plus", title: "Choose a photo folder",
                message: "OwnSpace reads the date each photo was taken from the photo itself and shows where every file would go. Nothing moves until you confirm."
            )
        }
    }

    private func apply() async {
        let how = model.grouping == .date ? "date" : "camera"
        let title = "\(model.kind == .copy ? "Copied" : "Sorted") \(model.source?.lastPathComponent ?? "photos") by \(how)"
        if let report = await activity.run(model.plan, title: title) { model.applied(report) }
    }
}
