import AppKit
import OwnSpaceOrganizer
import SwiftUI

struct PeopleView: View {
    @Bindable var model: PeopleModel
    @Environment(ActivityModel.self) private var activity
    @State private var confirming = false
    @State private var previewing = false
    @State private var opened: Opened?

    private struct Opened: Identifiable { let id: PersonGroup.ID }

    static let symbol = "person.2.crop.square.stack"

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(
                symbol: Self.symbol, colors: Palette.people, title: "People",
                subtitle: "Groups photos by the faces in them, on this Mac. Name the people you want, then file their photos into a folder each."
            ) {
                if model.hasScanned { HeaderFigure(value: model.shownGroups.count.formatted(), caption: "people found") }
            }
            HStack(spacing: 14) {
                settings
                results
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .confirmationDialog(ConfirmText.title(model.plan, kind: model.kind, noun: "photo"), isPresented: $confirming) {
            Button(model.kind == .copy ? "Copy" : "Move") { Task { await apply() } }
        } message: {
            Text(ConfirmText.message(kind: model.kind, destination: model.destination))
        }
        .sheet(item: $opened) { opened in
            PersonSheet(model: model, id: opened.id)
        }
        .sheet(isPresented: $previewing) {
            PlanPreviewSheet(groups: model.planGroups)
        }
    }

    // MARK: Settings

    private var settings: some View {
        SettingsColumn {
            SettingGroup("Photos") {
                FolderField(url: $model.source, placeholder: "Choose a photo folder…", message: "Choose the folder with your photos")
                Toggle("Include subfolders", isOn: $model.includeSubfolders)
                if let problem = model.folderProblem { WarningLabel(problem) }
            }

            SettingGroup("Grouping") {
                VStack(alignment: .leading, spacing: 2) {
                    Slider(value: $model.strictness, in: 0...1)
                    HStack {
                        Text("Join more")
                        Spacer()
                        if model.isGrouping { ProgressView().controlSize(.mini) }
                        Spacer()
                        Text("Split more")
                    }
                    .font(.caption)
                    .foregroundStyle(.quiet)
                }
                .disabled(!model.hasScanned)
                Toggle("Show people seen only once", isOn: $model.showSingles)
                if !model.removedFaces.isEmpty {
                    Button("Bring Back \(model.removedFaces.count.counted("Removed Face"))") { model.restoreRemoved() }
                        .glassButton()
                        .controlSize(.small)
                }
                Text("Grouping is approximate. Give two groups the same name to join them, and open a person to take out faces that aren’t them.")
                    .font(.caption)
                    .foregroundStyle(.quiet)
            }

            SettingGroup("Filing") {
                Toggle("Only people I’ve named", isOn: $model.onlyNamed)
                Toggle("Group photos go to everyone in them", isOn: $model.copyToEveryPerson)
                if model.copyToEveryPerson {
                    Text("The person largest in the photo gets it; everyone else gets a copy.")
                        .font(.caption)
                        .foregroundStyle(.quiet)
                }
                KindPicker(kind: $model.kind)
                FolderField(
                    url: $model.customDestination, placeholder: "A People folder in the photo folder",
                    message: "Choose where the people folders go", clearable: true
                )
            }

            ScanControl(
                title: model.hasScanned ? "Look Again" : "Find Faces", symbol: "person.crop.rectangle.stack",
                isScanning: model.scanner.isRunning, progressText: model.scanner.text, progressValue: model.scanner.value,
                enabled: model.canScan, start: { model.scan() }, stop: { model.stop() }
            )
        }
    }

    // MARK: Results

    private var results: some View {
        Group {
            if model.shownGroups.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 170), spacing: 14)], spacing: 14) {
                        ForEach(model.shownGroups) { group in
                            PersonCard(group: group, model: model) { opened = Opened(id: group.id) }
                        }
                    }
                    .padding(16)
                }
                .scrollBarInsideCard()
                .safeAreaInset(edge: .bottom) { actionBar }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(cornerRadius: 20)
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.scanner.isRunning {
            EmptyState(symbol: "person.crop.rectangle.stack", title: "Looking for faces…", message: model.scanner.text)
        } else if model.isGrouping {
            EmptyState(symbol: "person.2", title: "Grouping faces…", message: "Comparing \(model.faceCount.counted("face")).")
        } else if model.hasScanned {
            EmptyState(
                symbol: "person.crop.circle.badge.questionmark", title: "No people found",
                message: model.faceCount == 0
                    ? "None of the \(model.photosScanned.counted("photo")) shows a face clear enough to compare."
                    : "Everyone was seen only once. Turn on Show people seen only once, or move the slider towards Join more."
            )
        } else {
            EmptyState(
                symbol: "folder.badge.plus", title: "Choose a photo folder",
                message: "OwnSpace finds faces with Apple’s Vision, on this Mac; no photo leaves it. Looking through many photos takes a while."
            )
        }
    }

    private var actionBar: some View {
        ResultsActionBar(
            buttonTitle: model.kind == .copy ? "Copy" : "Move",
            busy: activity.isRunning,
            enabled: !model.plan.isEmpty,
            figure: model.photosInPlan.counted("photo"),
            caption: model.plan.isEmpty
                ? (model.onlyNamed && model.namedCount == 0 ? "Name someone to file their photos" : "Nothing to file")
                : "into \(model.planGroups.count.counted("folder"))",
            action: { confirming = true }
        ) {
            Button("Preview…") { previewing = true }
                .glassButton()
                .controlSize(.small)
                .disabled(model.plan.isEmpty)
        }
    }

    private func apply() async {
        let title = "\(model.kind == .copy ? "Copied" : "Filed") photos of \(model.planGroups.count.counted("person", "people"))"
        if let report = await activity.run(model.plan, title: title) { model.applied(report) }
    }
}

/// A person: their clearest face, their name, and how many photos they are in.
private struct PersonCard: View {
    let group: PersonGroup
    let model: PeopleModel
    let open: () -> Void
    @State private var draft = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 8) {
            Button(action: open) {
                FaceImage(face: group.cover, side: 108)
                    .overlay(alignment: .bottomTrailing) {
                        Text(group.photoCount.formatted())
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.5), in: Capsule())
                            .padding(5)
                    }
            }
            .buttonStyle(.plain)
            .help("Show every face of \(group.title)")

            TextField("Person \(group.number)", text: $draft)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.callout.weight(group.name.isEmpty ? .regular : .semibold))
                .focused($editing)
                .onSubmit(commit)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(.white.opacity(editing ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Text(group.photoCount.counted("photo"))
                .font(.caption)
                .foregroundStyle(.quiet)
        }
        .padding(10)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear { draft = group.name }
        .onChange(of: group.name) { _, name in draft = name }
        .onChange(of: editing) { _, now in if !now { commit() } }
        .contextMenu {
            Button("Show Faces…", action: open)
            Button("Ignore This Person") { model.ignore(group.id) }
        }
    }

    private func commit() {
        model.rename(group.id, to: draft)
    }
}

/// Every face in one person, to take out the ones that aren't them.
private struct PersonSheet: View {
    let model: PeopleModel
    let id: PersonGroup.ID
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let group = model.group(id) {
                HStack(spacing: 12) {
                    FaceImage(face: group.cover, side: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Person \(group.number)", text: $draft)
                            .textFieldStyle(.roundedBorder)
                            .font(.title3)
                            .onSubmit { model.rename(id, to: draft) }
                        Text("\(group.faces.count.counted("face")) in \(group.photoCount.counted("photo"))")
                            .font(.caption)
                            .foregroundStyle(.quiet)
                    }
                }
                Text("Right-click a face that isn’t \(group.title) to take it out or give it to someone else.")
                    .font(.caption)
                    .foregroundStyle(.quiet)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 10)], spacing: 10) {
                        ForEach(group.faces) { face in
                            FaceImage(face: face, side: 76)
                                .help(face.photo.lastPathComponent)
                                .contextMenu { menu(for: face, in: group) }
                        }
                    }
                }
                .frame(minHeight: 260)
                HStack {
                    Button("Ignore This Person", role: .destructive) {
                        model.ignore(id)
                        dismiss()
                    }
                    Spacer()
                    Button("Done") {
                        model.rename(id, to: draft)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .onAppear { draft = group.name }
            } else {
                // Joined with another person by name, or regrouped.
                Text("This person changed.").foregroundStyle(.quiet)
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 520)
    }

    @ViewBuilder
    private func menu(for face: DetectedFace, in group: PersonGroup) -> some View {
        Button("Not \(group.title)") { model.remove(face) }
        let others = model.groups.filter { $0.id != group.id }
        let named = others.filter { !$0.name.isEmpty }
        let shown = named.isEmpty ? Array(others.prefix(12)) : named
        if !shown.isEmpty {
            Menu("Move To") {
                ForEach(shown) { other in
                    Button(other.title) { model.move(face, to: other.id) }
                }
            }
        }
        Divider()
        Button("Open Photo") { NSWorkspace.shared.open(face.photo) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([face.photo]) }
    }
}

/// Where each photo will go, before anything happens.
private struct PlanPreviewSheet: View {
    let groups: [PlanGroup]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Where the photos go").font(.title3.bold())
            PlanList(groups: groups)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: 520)
    }
}
