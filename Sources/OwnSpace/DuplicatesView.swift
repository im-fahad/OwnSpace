import AppKit
import OwnSpaceOrganizer
import SwiftUI

struct DuplicatesView: View {
    @Bindable var model: DuplicatesModel
    @Environment(ActivityModel.self) private var activity
    @State private var confirming = false

    static let symbol = "doc.on.doc"

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(
                symbol: Self.symbol, colors: Palette.duplicates, title: "Duplicates",
                subtitle: "Files with the same contents, even under different names. Keep one of each and move or delete the rest."
            ) {
                if model.reclaimable > 0 { HeaderFigure(value: model.reclaimable.bytes, caption: "can be freed") }
            }
            HStack(spacing: 14) {
                settings
                results
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming) {
            Button(model.action.verb, role: model.action == .moveToFolder ? nil : .destructive) {
                Task { await apply() }
            }
        } message: {
            Text(confirmMessage)
        }
    }

    // MARK: Settings

    private var settings: some View {
        SettingsColumn {
            SettingGroup("Folders") {
                ForEach(model.folders, id: \.self) { folder in
                    HStack(spacing: 8) {
                        Image(systemName: folder.folderSymbol)
                        Text(folder.displayPath).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button { model.remove(folder) } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.quiet)
                        }
                        .buttonStyle(.plain)
                        .help("Remove")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .help(folder.path(percentEncoded: false))
                }
                Button {
                    model.add(FolderPanel.choose(message: "Choose folders to search for duplicates", multiple: true))
                } label: {
                    Label("Add Folder…", systemImage: "plus")
                }
                .glassButton()
                .controlSize(.small)
                Text("Add folders on your Mac and on external drives to find copies across them. You can drop folders here too.")
                    .font(.caption)
                    .foregroundStyle(.quiet)
                if let problem = model.folderProblem { WarningLabel(problem) }
            }

            SettingGroup("Compare") {
                Picker("Files", selection: $model.mediaOnly) {
                    Text("All files").tag(false)
                    Text("Photos and videos").tag(true)
                }
                Picker("Size", selection: $model.sizeFloor) {
                    ForEach(DuplicatesModel.SizeFloor.allCases) { Text($0.title).tag($0) }
                }
            }

            SettingGroup("Keep") {
                Picker("Keep", selection: $model.keepRule) {
                    ForEach(KeepRule.allCases) { Text($0.title).tag($0) }
                }
                Picker("Prefer", selection: $model.preferredFolder) {
                    Text("Any folder").tag(URL?.none)
                    ForEach(model.folders, id: \.self) { Text($0.lastPathComponent).tag(URL?.some($0)) }
                }
                Text("Copies in the preferred folder are kept first. Click any copy in the list to keep that one instead.")
                    .font(.caption)
                    .foregroundStyle(.quiet)
            }

            ScanControl(
                title: model.hasScanned ? "Scan Again" : "Find Duplicates", symbol: "magnifyingglass",
                isScanning: model.isScanning, progressText: model.progressText, progressValue: model.progressValue,
                enabled: model.canScan, start: { model.scan() }, stop: { model.stop() }
            )
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        }
    }

    // MARK: Results

    private var results: some View {
        Group {
            if model.groups.isEmpty {
                if model.isScanning {
                    EmptyState(symbol: "magnifyingglass", title: "Looking for duplicates…", message: model.progressText)
                } else if model.allHandled {
                    EmptyState(
                        symbol: "checkmark.circle", title: "All done",
                        message: "One copy of each file is left where it was. Undo is in History if you change your mind."
                    )
                } else if model.hasScanned {
                    EmptyState(
                        symbol: "checkmark.seal", title: "No duplicates",
                        message: "Every one of the \(model.filesScanned.formatted()) files checked is one of a kind."
                    )
                } else {
                    EmptyState(
                        symbol: "plus.rectangle.on.folder", title: "Add a folder to start",
                        message: "OwnSpace compares what is inside each file, so renamed copies are found too. Nothing changes until you confirm."
                    )
                }
            } else {
                List {
                    ForEach(model.groups) { group in
                        Section {
                            ForEach(group.files) { file in
                                row(file, in: group)
                                    .listRowBackground(Color.clear)
                            }
                        } header: {
                            header(group)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .scrollBarInsideCard()
                .safeAreaInset(edge: .bottom) { actionBar }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(cornerRadius: 20)
    }

    private func header(_ group: DuplicateGroup) -> some View {
        HStack(spacing: 8) {
            Toggle("Include", isOn: Binding(get: { model.isIncluded(group) }, set: { model.setIncluded($0, group) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help("Include this group")
            Text("\(group.files.count) copies").fontWeight(.semibold)
            Text("· \(group.size.bytes) each").foregroundStyle(.quiet)
            if group.spansDrives {
                Label("on different drives", systemImage: "externaldrive")
                    .font(.caption)
                    .foregroundStyle(.quiet)
            }
            Spacer()
            Text("\(group.wastedBytes.bytes) extra").foregroundStyle(.quiet).monospacedDigit()
        }
        .font(.callout)
        .textCase(nil)
    }

    private func row(_ file: ScannedFile, in group: DuplicateGroup) -> some View {
        let kept = model.isKept(file, in: group)
        let place = [group.spansDrives ? file.volume : nil, file.url.deletingLastPathComponent().displayPath]
            .compactMap { $0 }
            .joined(separator: " · ")
        return Button {
            model.keep(file, in: group)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: kept ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(kept ? AnyShapeStyle(Color.white) : AnyShapeStyle(.faint))
                    .contentTransition(.symbolEffect(.replace))
                FileThumbnail(url: file.url, side: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                    Text(place)
                        .font(.caption)
                        .foregroundStyle(.quiet)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if let modified = file.modified {
                    Text(modified.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(.quiet)
                }
                Text(kept ? "Keep" : model.action.verb)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.white.opacity(kept ? 0.26 : 0.08), in: Capsule())
                    .frame(minWidth: 60)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(model.isIncluded(group) ? 1 : 0.45)
        .help(kept ? "This copy stays where it is" : "Click to keep this copy instead")
        .contextMenu {
            Button("Keep This Copy") { model.keep(file, in: group) }
            FileMenu(url: file.url)
        }
    }

    private var actionBar: some View {
        ResultsActionBar(
            buttonTitle: model.action.verb,
            busy: activity.isRunning,
            enabled: model.extraCount > 0,
            figure: model.reclaimable.bytes,
            caption: "\(model.extraCount.formatted()) extra \(model.extraCount == 1 ? "copy" : "copies")",
            action: { confirming = true }
        ) {
            VStack(alignment: .leading, spacing: 4) {
                Picker("Extra copies", selection: $model.action) {
                    ForEach(DuplicateAction.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                if model.action == .moveToFolder, let destination = model.destination {
                    Button {
                        if let picked = FolderPanel.choose(message: "Choose where extra copies go", startingAt: destination).first {
                            model.customDestination = picked
                        }
                    } label: {
                        Text("Into \(destination.displayPath)").lineLimit(1).truncationMode(.middle)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .help("Choose another folder")
                }
            }
        }
    }

    // MARK: Applying

    private func apply() async {
        let title: String = switch model.action {
        case .moveToFolder: "Moved duplicates into \(model.destination?.lastPathComponent ?? DuplicatePlanner.folderName)"
        case .trash: "Moved duplicates to the Trash"
        case .delete: "Deleted duplicates"
        }
        if let report = await activity.run(model.plan(), title: title) { model.applied(report) }
    }

    private var confirmTitle: String {
        let count = model.extraCount
        let copies = "\(count.formatted()) extra \(count == 1 ? "copy" : "copies")"
        return switch model.action {
        case .moveToFolder: "Move \(copies)?"
        case .trash: "Move \(copies) to the Trash?"
        case .delete: "Delete \(copies) permanently?"
        }
    }

    private var confirmMessage: String {
        let stays = "One copy of each file stays where it is."
        return switch model.action {
        case .moveToFolder:
            "They go into \(model.destination?.displayPath ?? "the folder"), inside folders named like the ones they came from. \(stays) You can undo this in History."
        case .trash:
            "\(stays) On an external drive, the space comes back once you empty the Trash. You can undo this in History."
        case .delete:
            "\(model.reclaimable.bytes) is freed right away. \(stays) This can't be undone."
        }
    }
}
