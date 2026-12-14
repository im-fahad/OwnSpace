import OwnSpaceOrganizer
import SwiftUI

struct FileTypesView: View {
    @Bindable var model: FileTypesModel
    @Environment(ActivityModel.self) private var activity
    @State private var confirming = false

    static let symbol = "square.grid.3x3.square"

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(
                symbol: Self.symbol, colors: Palette.fileTypes, title: "File Types",
                subtitle: "Tidies a busy folder such as Downloads or Desktop into Documents, Images, Installers and more."
            ) {
                if model.hasScanned { HeaderFigure(value: model.files.count.formatted(), caption: "files found") }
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
                FolderField(url: $model.source, placeholder: "Choose a folder to tidy…", message: "Choose a folder to tidy, such as Downloads")
                Toggle("Include subfolders", isOn: $model.includeSubfolders)
                if model.includeSubfolders {
                    Text("Files come out of their subfolders too. Folders that are code projects are left alone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let problem = model.folderProblem { WarningLabel(problem) }
            }

            SettingGroup("Types") {
                ForEach(FileCategory.allCases) { category in
                    Toggle(isOn: Binding(get: { model.isEnabled(category) }, set: { model.setEnabled($0, category) })) {
                        HStack(spacing: 8) {
                            Image(systemName: category.symbol).frame(width: 18)
                            Text(category.rawValue)
                            Spacer(minLength: 4)
                            if let count = model.counts[category] {
                                Text(count.formatted()).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
            }

            SettingGroup("Put them") {
                KindPicker(kind: $model.kind)
                FolderField(
                    url: $model.customDestination, placeholder: "In the same folder",
                    message: "Choose where the type folders go", clearable: true
                )
            }

            ScanControl(
                title: model.hasScanned ? "Look Again" : "Look at Files", symbol: "magnifyingglass",
                isScanning: model.scanner.isRunning, progressText: model.scanner.text, progressValue: model.scanner.value,
                enabled: model.canScan, start: { model.scan() }, stop: { model.stop() }
            )
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.scanner.isRunning {
            EmptyState(symbol: "magnifyingglass", title: "Looking at files…", message: model.scanner.text)
        } else if model.hasScanned {
            EmptyState(
                symbol: "checkmark.seal", title: model.files.isEmpty ? "No files here" : "Everything is in place",
                message: model.files.isEmpty
                    ? "This folder has no files outside its subfolders. Turn on Include subfolders to look deeper."
                    : "Every file of the types you chose is already in its folder."
            )
        } else {
            EmptyState(
                symbol: "folder.badge.plus", title: "Choose a folder to tidy",
                message: "OwnSpace shows where every file would go, by type. Nothing moves until you confirm."
            )
        }
    }

    private func apply() async {
        let title = "\(model.kind == .copy ? "Copied" : "Tidied") \(model.source?.lastPathComponent ?? "a folder") by type"
        if let report = await activity.run(model.plan, title: title) { model.applied(report) }
    }
}
