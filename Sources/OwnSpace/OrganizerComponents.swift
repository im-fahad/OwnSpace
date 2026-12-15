import AppKit
import OwnSpaceOrganizer
import QuickLookThumbnailing
import SwiftUI

// Pieces shared by the Duplicates, Organize and History screens. Each of those screens has the
// Uninstaller's shape: a header, then settings on the left and results on the right, both glass.

struct ScreenHeader<Trailing: View>: View {
    let symbol: String
    let colors: [Color]
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 16) {
            HeroArt(symbol: symbol, colors: colors, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.bold()).foregroundStyle(.white)
                Text(subtitle)
                    .foregroundStyle(.quiet)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
    }
}

/// A large figure with a caption, for the right end of a header.
struct HeaderFigure: View {
    let value: String
    let caption: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(value)
                .font(.system(.title, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
            Text(caption).font(.caption).foregroundStyle(.quiet)
        }
    }
}

/// The left column: settings in a glass card that scrolls when the window is short.
struct SettingsColumn<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .frame(width: 300)
        .glassCard(cornerRadius: 20)
    }
}

struct SettingGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.quiet)
                .textCase(.uppercase)
            content
        }
        .toggleStyle(.checkbox)
    }
}

/// A folder picked with the open panel or dropped from Finder.
struct FolderField: View {
    @Binding var url: URL?
    var placeholder = "Choose a folder…"
    var message = "Choose a folder"
    var clearable = false
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if let picked = FolderPanel.choose(message: message, startingAt: url).first { url = picked }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: url.map(\.folderSymbol) ?? "folder.badge.plus")
                    Text(url?.displayPath ?? placeholder)
                        .foregroundStyle(url == nil ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(.white.opacity(targeted ? 0.24 : 0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(url?.path(percentEncoded: false) ?? message)
            if clearable, url != nil {
                Button { url = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.quiet)
                }
                .buttonStyle(.plain)
                .help("Use the default")
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let folder = urls.first(where: \.isFolder) else { return false }
            url = folder
            return true
        } isTargeted: { targeted = $0 }
    }
}

struct WarningLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.yellow)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Move or Copy, for the organizers.
struct KindPicker: View {
    @Binding var kind: FileOperationKind

    var body: some View {
        Picker("Files", selection: $kind) {
            Text("Move").tag(FileOperationKind.move)
            Text("Copy").tag(FileOperationKind.copy)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

/// A primary button for the bottom of a settings column, or the progress of the work it started.
struct ScanControl: View {
    let title: String
    let symbol: String
    let isScanning: Bool
    let progressText: String
    let progressValue: Double?
    let enabled: Bool
    let start: () -> Void
    let stop: () -> Void

    var body: some View {
        if isScanning {
            VStack(alignment: .leading, spacing: 6) {
                if let progressValue {
                    ProgressView(value: progressValue).tint(.white)
                } else {
                    ProgressView().progressViewStyle(.linear).tint(.white)
                }
                HStack(alignment: .top) {
                    Text(progressText)
                        .font(.caption)
                        .foregroundStyle(.quiet)
                        .monospacedDigit()
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    Button("Stop", action: stop)
                        .glassButton()
                        .controlSize(.small)
                }
            }
        } else {
            Button(action: start) {
                Label(title, systemImage: symbol).frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true)
            .controlSize(.large)
            .disabled(!enabled)
        }
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 36, weight: .light))
            Text(title)
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .frame(maxWidth: 380)
        }
        .foregroundStyle(.quiet)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The bottom of a results card: a note on the left, a figure on the right, the round button centered.
struct ResultsActionBar<Leading: View>: View {
    let buttonTitle: String
    let busy: Bool
    let enabled: Bool
    let figure: String
    let caption: String
    let action: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        ZStack {
            // Each side gets half of what the button leaves, so long text truncates instead of
            // running under it.
            HStack(spacing: 0) {
                leading.frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 124, height: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(figure)
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(caption).font(.caption).foregroundStyle(.quiet)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            RoundActionButton(title: buttonTitle, busy: busy, enabled: enabled, action: action)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }
}

// MARK: Plan preview

/// Planned operations that land in the same folder.
struct PlanGroup: Identifiable {
    let id: String
    let operations: [PlannedOperation]
    let size: Int64

    static func make(_ plan: [PlannedOperation]) -> [PlanGroup] {
        Dictionary(grouping: plan, by: \.group)
            .map { folder, operations in
                PlanGroup(
                    id: folder,
                    operations: operations.sorted { $0.source.lastPathComponent.localizedStandardCompare($1.source.lastPathComponent) == .orderedAscending },
                    size: operations.reduce(0) { $0 + $1.size }
                )
            }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
}

/// Where every file will go: one row per folder, opening to show its files.
struct PlanList: View {
    let groups: [PlanGroup]
    private static let shownPerFolder = 300

    var body: some View {
        List {
            ForEach(groups) { group in
                DisclosureGroup {
                    ForEach(group.operations.prefix(Self.shownPerFolder)) { operation in
                        PlanRow(operation: operation)
                    }
                    if group.operations.count > Self.shownPerFolder {
                        Text("and \(group.operations.count - Self.shownPerFolder) more")
                            .font(.caption)
                            .foregroundStyle(.quiet)
                    }
                } label: {
                    HStack(spacing: 10) {
                        SymbolTile(symbol: "folder.fill", tint: .white.opacity(0.25), size: 24)
                        Text(group.id).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(group.operations.count.formatted())
                            .monospacedDigit()
                            .foregroundStyle(.quiet)
                        Text(group.size.bytes)
                            .monospacedDigit()
                            .foregroundStyle(.quiet)
                            .frame(minWidth: 72, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                }
                .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
    }
}

/// The results card of an organizer: where each file will go, and the button that does it.
struct PlanCard<Empty: View>: View {
    let groups: [PlanGroup]
    let kind: FileOperationKind
    let destination: URL?
    let busy: Bool
    let apply: () -> Void
    @ViewBuilder var empty: Empty

    private var count: Int { groups.reduce(0) { $0 + $1.operations.count } }
    private var size: Int64 { groups.reduce(0) { $0 + $1.size } }

    var body: some View {
        Group {
            if groups.isEmpty {
                empty
            } else {
                PlanList(groups: groups)
                    .scrollBarInsideCard()
                    .safeAreaInset(edge: .bottom) {
                        ResultsActionBar(
                            buttonTitle: kind == .copy ? "Copy" : "Move",
                            busy: busy,
                            enabled: count > 0,
                            figure: count.counted("file"),
                            caption: "\(groups.count.counted("folder")) · \(size.bytes)",
                            action: apply
                        ) {
                            if let destination {
                                Label(destination.displayPath, systemImage: destination.folderSymbol)
                                    .font(.caption)
                                    .foregroundStyle(.quiet)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help("New folders go here")
                            }
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(cornerRadius: 20)
    }
}

/// What the confirmation asks before an organizer runs.
enum ConfirmText {
    /// The question asked before any organizer runs.
    static func title(_ plan: [PlannedOperation], kind: FileOperationKind, noun: String = "file") -> String {
        let folders = Set(plan.map(\.group)).count
        return "\(kind == .copy ? "Copy" : "Move") \(plan.count.counted(noun)) into \(folders.counted("folder"))?"
    }

    static func message(kind: FileOperationKind, destination: URL?) -> String {
        let place = destination.map { "The folders are made in \($0.displayPath). " } ?? ""
        let what = kind == .copy ? "The originals stay where they are. " : ""
        return place + what + "A file never replaces another: if the name is taken, it gets a number. You can undo this in History."
    }
}

private struct PlanRow: View {
    let operation: PlannedOperation

    var body: some View {
        HStack(spacing: 10) {
            FileThumbnail(url: operation.source, side: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(operation.source.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(operation.source.deletingLastPathComponent().displayPath)
                    .font(.caption)
                    .foregroundStyle(.quiet)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if operation.kind == .copy {
                Text("copy").font(.caption).foregroundStyle(.quiet)
            }
            Text(operation.size.bytes).font(.caption).monospacedDigit().foregroundStyle(.quiet)
        }
        .contextMenu { FileMenu(url: operation.source) }
    }
}

struct FileMenu: View {
    let url: URL

    var body: some View {
        Button("Open") { NSWorkspace.shared.open(url) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}

// MARK: Pictures

/// A photo or video preview from Quick Look, or the file's icon for anything else.
struct FileThumbnail: View {
    let url: URL
    var side: CGFloat = 32
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.2, style: .continuous))
        .task(id: url) { image = await Thumbnails.shared.image(for: url, side: side) }
    }
}

@MainActor
final class Thumbnails {
    static let shared = Thumbnails()
    private let cache = NSCache<NSString, NSImage>()

    init() { cache.countLimit = 3000 }

    func image(for url: URL, side: CGFloat) async -> NSImage? {
        guard FileKinds.mediaKind(of: url) != .other else { return nil }
        let key = "\(Int(side))|\(url.path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let cgImage = await Self.render(url, pixels: side * 2) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: side, height: side))
        cache.setObject(image, forKey: key)
        return image
    }

    private nonisolated static func render(_ url: URL, pixels: CGFloat) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: pixels, height: pixels), scale: 1, representationTypes: .thumbnail
        )
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }
}

struct FaceImage: View {
    let face: DetectedFace
    var side: CGFloat = 64

    var body: some View {
        Group {
            if let image = FaceImages.shared.image(for: face) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.08)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
    }
}

@MainActor
final class FaceImages {
    static let shared = FaceImages()
    private let cache = NSCache<NSUUID, NSImage>()

    func image(for face: DetectedFace) -> NSImage? {
        let key = face.id as NSUUID
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(data: face.thumbnail) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: Running

/// Covers the screen while files move, with a way to stop between files.
struct ActivityOverlay: View {
    @Environment(ActivityModel.self) private var activity

    var body: some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(activity.title).font(.headline).lineLimit(2)
                ProgressView(value: Double(activity.done), total: Double(max(activity.total, 1)))
                    .tint(.white)
                HStack {
                    Text("\(activity.done.formatted()) of \(activity.total.formatted()) files")
                        .font(.callout)
                        .foregroundStyle(.quiet)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Spacer()
                    if activity.canStop {
                        Button("Stop") { activity.stop() }
                            .glassButton()
                    }
                }
            }
            .padding(24)
            .frame(width: 380)
            .glassCard(cornerRadius: 24)
        }
    }
}

// MARK: Folders

@MainActor
enum FolderPanel {
    static func choose(message: String, startingAt folder: URL? = nil, multiple: Bool = false) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = multiple
        panel.message = message
        panel.prompt = "Choose"
        if let folder { panel.directoryURL = folder }
        return panel.runModal() == .OK ? panel.urls : []
    }
}

extension URL {
    var isFolder: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }

    /// "~/Pictures/2024", or "/Volumes/T7/Photos" on an external drive.
    var displayPath: String { (path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath }

    var folderSymbol: String { path.hasPrefix("/Volumes/") ? "externaldrive.fill" : "folder.fill" }
}
