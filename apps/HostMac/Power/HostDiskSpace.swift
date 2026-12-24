import CoreProtocol
import Foundation

enum HostDiskSpace {
    static func read() -> CleanupDiskSpace? {
        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacityForImportantUsage
              ?? values.volumeAvailableCapacity.map(Int64.init)
        else {
            return nil
        }
        let totalBytes = UInt64(max(0, total))
        return try? CleanupDiskSpace(
            availableBytes: min(totalBytes, UInt64(max(0, available))),
            totalBytes: totalBytes
        )
    }
}
