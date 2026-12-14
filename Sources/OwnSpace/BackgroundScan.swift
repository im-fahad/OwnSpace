import Foundation
import Observation

/// Progress a background scan reports: a line of text and, when known, how far along it is.
typealias ScanReport = @Sendable (String, Double?) -> Void

/// Runs one scan at a time off the main thread for an organizer screen. Starting again or stopping
/// drops whatever the earlier run would still report.
@MainActor @Observable
final class BackgroundScan {
    private(set) var isRunning = false
    private(set) var text = ""
    private(set) var value: Double?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var runID = UUID()

    func start<T: Sendable>(
        _ text: String,
        work: @escaping @Sendable (_ report: @escaping ScanReport) async throws -> T,
        done: @escaping @MainActor @Sendable (T) -> Void
    ) {
        task?.cancel()
        let id = UUID()
        runID = id
        self.text = text
        value = nil
        isRunning = true
        let report: ScanReport = { text, value in
            Task { @MainActor in self.update(id, text, value) }
        }
        task = Task.detached(priority: .userInitiated) {
            let result = try? await work(report)
            await self.finish(id, result, done)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        runID = UUID()
        isRunning = false
        text = ""
        value = nil
    }

    private func update(_ id: UUID, _ text: String, _ value: Double?) {
        guard id == runID, isRunning else { return }
        self.text = text
        self.value = value
    }

    private func finish<T>(_ id: UUID, _ result: T?, _ done: @MainActor (T) -> Void) {
        guard id == runID else { return }
        isRunning = false
        text = ""
        value = nil
        task = nil
        if let result { done(result) }
    }
}

extension Int {
    /// "1 photo", "2,140 photos".
    func counted(_ singular: String, _ plural: String? = nil) -> String {
        "\(formatted()) \(self == 1 ? singular : plural ?? singular + "s")"
    }
}
