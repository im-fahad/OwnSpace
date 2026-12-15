import Foundation

/// How full the disk with the home folder is.
public struct DiskSpace: Equatable, Sendable {
    public let name: String
    public let total: Int64
    public let free: Int64

    public init?(name: String, total: Int64, free: Int64) {
        guard total > 0 else { return nil }
        self.name = name
        self.total = total
        self.free = min(max(free, 0), total)
    }

    public var used: Int64 { total - free }

    /// The share of the disk that `bytes` takes, from 0 to 1.
    public func fraction(_ bytes: Int64) -> Double {
        min(max(Double(bytes) / Double(total), 0), 1)
    }

    /// Reads the disk `url` is on. Free space includes what macOS clears by itself when it needs room,
    /// so it matches Finder and System Settings.
    public static func current(at url: URL = FileManager.default.homeDirectoryForCurrentUser) -> DiskSpace? {
        let keys: Set<URLResourceKey> = [
            .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys), let total = values.volumeTotalCapacity else { return nil }
        // Disks that are not APFS report zero for the first of the two.
        let important = values.volumeAvailableCapacityForImportantUsage ?? 0
        let free = important > 0 ? important : Int64(values.volumeAvailableCapacity ?? 0)
        return DiskSpace(name: values.volumeLocalizedName ?? "Disk", total: Int64(total), free: free)
    }
}
