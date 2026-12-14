import Foundation

enum ConcurrentWork {
    /// Runs `transform` over `items` with at most `limit` running at once, keeping the input order and
    /// dropping nil results. `onProgress` gets the number finished so far after each item.
    static func map<T: Sendable, R: Sendable>(
        _ items: [T],
        limit: Int,
        onProgress: (@Sendable (Int) -> Void)? = nil,
        _ transform: @escaping @Sendable (T) async throws -> R?
    ) async throws -> [R] {
        guard !items.isEmpty else { return [] }
        return try await withThrowingTaskGroup(of: (Int, R?).self) { group in
            var results = [R?](repeating: nil, count: items.count)
            var next = 0
            var finished = 0
            while next < min(max(limit, 1), items.count) {
                let index = next
                let item = items[index]
                group.addTask { (index, try await transform(item)) }
                next += 1
            }
            while let done = try await group.next() {
                results[done.0] = done.1
                finished += 1
                onProgress?(finished)
                if next < items.count {
                    let index = next
                    let item = items[index]
                    group.addTask { (index, try await transform(item)) }
                    next += 1
                }
            }
            return results.compactMap { $0 }
        }
    }
}
