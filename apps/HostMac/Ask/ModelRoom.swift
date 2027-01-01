import Darwin
import Foundation

enum ModelRoom {
    private static let leastMemory: UInt64 = 16 << 30
    private static let normalPressure: Int32 = 1

    static var isFree: Bool {
        isFree(memory: ProcessInfo.processInfo.physicalMemory, pressure: pressure)
    }

    static func isFree(memory: UInt64, pressure: Int32?) -> Bool {
        memory >= leastMemory && pressure == normalPressure
    }

    private static var pressure: Int32? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
            return nil
        }
        return level
    }
}
