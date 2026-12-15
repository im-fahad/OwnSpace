import Foundation
import Observation
import OwnSpaceOrganizer

/// Carries out the file operations of every organizer screen, one run at a time, and keeps the
/// History that Undo works from.
@MainActor @Observable
final class ActivityModel {
    struct Outcome: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private(set) var history: [JournalEntry] = []
    private(set) var isRunning = false
    private(set) var title = ""
    private(set) var done = 0
    private(set) var total = 0
    private(set) var canStop = false
    /// Goes up whenever files were changed, so screens holding older results know to drop them.
    private(set) var changes = 0
    var outcome: Outcome?

    @ObservationIgnored private let store = JournalStore()
    @ObservationIgnored private var cancel: (() -> Void)?

    init() {
        history = store.entries
    }

    /// Runs the plan in the background and records it in History. Nil when there was nothing to do
    /// or another run is still going.
    @discardableResult
    func run(_ operations: [PlannedOperation], title: String) async -> ExecutionReport? {
        guard !operations.isEmpty, !isRunning else { return nil }
        begin(title, total: operations.count, stoppable: true)
        let task = Task.detached(priority: .userInitiated) {
            FileOperationExecutor.execute(operations, title: title) { done, total in
                if done % 10 == 0 || done == total { Task { @MainActor in self.advance(to: done) } }
            }
        }
        cancel = { task.cancel() }
        let report = await task.value
        end()
        if !report.entry.operations.isEmpty {
            store.add(report.entry)
            history = store.entries
            changes += 1
        }
        outcome = Outcome(title: report.failures.isEmpty ? "Done" : "Done, with problems", message: Self.describe(report))
        return report
    }

    func undo(_ entry: JournalEntry) async {
        guard entry.canUndo, !isRunning else { return }
        begin("Undoing “\(entry.title)”", total: entry.operations.count, stoppable: false)
        let report = await Task.detached(priority: .userInitiated) {
            FileOperationExecutor.undo(entry) { done, total in
                if done % 10 == 0 || done == total { Task { @MainActor in self.advance(to: done) } }
            }
        }.value
        end()
        if report.remaining.isEmpty {
            store.markUndone(entry.id)
        } else {
            store.keepOnly(report.remaining, in: entry.id)
        }
        history = store.entries
        changes += 1

        var lines = ["\(report.restored.formatted()) \(report.restored == 1 ? "file" : "files") put back."]
        if !report.failures.isEmpty {
            lines.append("\(report.failures.count) could not be: " + report.failures.prefix(3).map(\.message).joined(separator: " "))
            lines.append("They stay in History, so you can try again, for example after connecting a drive.")
        }
        outcome = Outcome(title: report.failures.isEmpty ? "Undone" : "Partly undone", message: lines.joined(separator: "\n"))
    }

    /// Adds a run done elsewhere, such as a cleanup, to History so it can be undone there.
    func record(_ entry: JournalEntry) {
        guard !entry.operations.isEmpty else { return }
        store.add(entry)
        history = store.entries
    }

    func stop() { cancel?() }

    func clearHistory() {
        store.removeAll()
        history = []
    }

    private func begin(_ title: String, total: Int, stoppable: Bool) {
        self.title = title
        self.total = total
        done = 0
        canStop = stoppable
        isRunning = true
    }

    private func advance(to done: Int) {
        guard isRunning else { return }
        self.done = done
    }

    private func end() {
        isRunning = false
        cancel = nil
    }

    static func describe(_ report: ExecutionReport) -> String {
        let entry = report.entry
        let verbs: [(FileOperationKind, String)] = [
            (.move, "moved"), (.copy, "copied"), (.trash, "moved to the Trash"), (.delete, "deleted for good"),
        ]
        let parts = verbs.compactMap { kind, verb -> String? in
            let count = entry.count(kind)
            return count == 0 ? nil : "\(count.formatted()) \(count == 1 ? "file" : "files") \(verb)"
        }
        var lines = [parts.isEmpty ? "Nothing changed." : parts.joined(separator: ", ") + "."]
        if report.cancelled { lines.append("Stopped before the end. What was done is in History.") }
        if !report.failures.isEmpty {
            lines.append("\(report.failures.count) could not be changed: " + report.failures.prefix(3).map(\.message).joined(separator: " "))
        }
        if entry.count(.trash) > 0 { lines.append("Files in the Trash still use space until you empty it.") }
        if entry.canUndo { lines.append("You can undo this in History.") }
        return lines.joined(separator: "\n")
    }
}
