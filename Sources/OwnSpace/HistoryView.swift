import AppKit
import OwnSpaceOrganizer
import SwiftUI

/// What the cleaner and the organizers did, newest first, with Undo.
struct HistoryView: View {
    @Environment(ActivityModel.self) private var activity
    @State private var undoing: JournalEntry?
    @State private var clearing = false

    static let symbol = "clock.arrow.circlepath"

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(
                symbol: Self.symbol, colors: Palette.history, title: "History",
                subtitle: "Everything the cleaner, Duplicates and the organizers moved, copied or deleted. Undo puts files back where they were."
            ) {
                if !activity.history.isEmpty {
                    Button("Clear History…") { clearing = true }
                        .glassButton()
                        .disabled(activity.isRunning)
                }
            }
            Group {
                if activity.history.isEmpty {
                    EmptyState(
                        symbol: "clock", title: "Nothing yet",
                        message: "When you clean caches, or move, copy or delete files with Duplicates, Photos, People or File Types, it shows up here."
                    )
                } else {
                    List {
                        ForEach(activity.history) { entry in
                            row(entry).listRowBackground(Color.clear)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .scrollBarInsideCard()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassCard(cornerRadius: 20)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .confirmationDialog(
            "Undo “\(undoing?.title ?? "")”?",
            isPresented: Binding(get: { undoing != nil }, set: { if !$0 { undoing = nil } }),
            presenting: undoing
        ) { entry in
            Button("Undo") { Task { await activity.undo(entry) } }
        } message: { entry in
            Text(undoMessage(entry))
        }
        .confirmationDialog("Clear History?", isPresented: $clearing) {
            Button("Clear", role: .destructive) { activity.clearHistory() }
        } message: {
            Text("Your files stay where they are now, but these changes can no longer be undone.")
        }
    }

    private func row(_ entry: JournalEntry) -> some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: symbol(for: entry), tint: .white.opacity(0.22), size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).fontWeight(.medium).lineLimit(1)
                Text(summary(entry))
                    .font(.caption)
                    .foregroundStyle(.quiet)
                    .lineLimit(1)
            }
            Spacer(minLength: 10)
            Text(entry.date.formatted(.relative(presentation: .named)))
                .font(.caption)
                .foregroundStyle(.quiet)
                .help(entry.date.formatted(date: .complete, time: .shortened))
            if entry.undone {
                Text("Undone")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.quiet)
                    .frame(width: 76)
            } else if entry.canUndo {
                Button("Undo…") { undoing = entry }
                    .glassButton()
                    .controlSize(.small)
                    .disabled(activity.isRunning)
                    .frame(width: 76)
            } else {
                Text("Can’t undo")
                    .font(.caption)
                    .foregroundStyle(.quiet)
                    .frame(width: 76)
                    .help("Files deleted permanently can't be brought back.")
            }
        }
        .padding(.vertical, 4)
        .opacity(entry.undone ? 0.6 : 1)
        .contextMenu {
            if let folder = entry.operations.first(where: { $0.kind != .delete && !$0.destination.isEmpty }) {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: entry.undone ? folder.source : folder.destination)])
                }
            }
        }
    }

    private func symbol(for entry: JournalEntry) -> String {
        if entry.count(.delete) > 0 { return "xmark.bin" }
        if entry.count(.trash) > 0 { return "trash" }
        if entry.count(.copy) > entry.count(.move) { return "doc.on.doc" }
        return "folder"
    }

    private func summary(_ entry: JournalEntry) -> String {
        let parts: [(FileOperationKind, String)] = [(.move, "moved"), (.copy, "copied"), (.trash, "to the Trash"), (.delete, "deleted")]
        return parts.compactMap { kind, verb in
            let count = entry.count(kind)
            return count == 0 ? nil : "\(count.counted("file")) \(verb)"
        }
        .joined(separator: ", ")
    }

    private func undoMessage(_ entry: JournalEntry) -> String {
        var lines: [String] = []
        let back = entry.count(.move) + entry.count(.trash)
        if back > 0 { lines.append("\(back.counted("file")) \(back == 1 ? "goes" : "go") back where \(back == 1 ? "it was" : "they were").") }
        if entry.count(.copy) > 0 { lines.append("\(entry.count(.copy).counted("copy", "copies")) \(entry.count(.copy) == 1 ? "goes" : "go") to the Trash.") }
        if entry.count(.delete) > 0 { lines.append("Files deleted permanently can't come back.") }
        lines.append("Files moved from an external drive need that drive connected.")
        return lines.joined(separator: " ")
    }
}
