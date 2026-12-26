import CoreProtocol
import Foundation

enum HostDiskSpace {
    static func read() -> CleanupDiskSpace? {
        guard let space = space(at: "/") else {
            return nil
        }
        return try? CleanupDiskSpace(
            availableBytes: min(space.total, space.available),
            totalBytes: space.total
        )
    }

    static func availableBytes(at folder: URL) -> UInt64? {
        space(at: folder.path)?.available
    }

    private static func space(at path: String) -> (available: UInt64, total: UInt64)? {
        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity
        else {
            return nil
        }
        let withPurgeable = values.volumeAvailableCapacityForImportantUsage ?? 0
        guard let available = withPurgeable > 0 ? withPurgeable : values.volumeAvailableCapacity.map(Int64.init) else {
            return nil
        }
        return (UInt64(max(0, available)), UInt64(max(0, total)))
    }
}
