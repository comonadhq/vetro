import CoreProtocol
import Darwin
import Foundation
import IOKit.ps
import Synchronization

struct HostCPUTickSample: Equatable, Sendable {
    let user: UInt64
    let system: UInt64
    let idle: UInt64
    let nice: UInt64

    var activeTicks: UInt64 {
        user.addingReportingOverflow(system).partialValue.addingReportingOverflow(nice).partialValue
    }

    var totalTicks: UInt64 {
        activeTicks.addingReportingOverflow(idle).partialValue
    }
}

struct HostMemoryPageSample: Equatable, Sendable {
    let pageSize: UInt64
    let totalBytes: UInt64
    let activePages: UInt64
    let wiredPages: UInt64
    let compressedPages: UInt64
    let freePages: UInt64
    let inactivePages: UInt64
    let speculativePages: UInt64
    let purgeablePages: UInt64
}

enum HostResourceCalculator {
    static func cpuUsagePermille(previous: HostCPUTickSample?, current: HostCPUTickSample) -> UInt16 {
        let activeDelta: UInt64
        let totalDelta: UInt64
        if let previous {
            let userDelta = current.user &- previous.user
            let systemDelta = current.system &- previous.system
            let niceDelta = current.nice &- previous.nice
            let idleDelta = current.idle &- previous.idle
            activeDelta = userDelta &+ systemDelta &+ niceDelta
            totalDelta = activeDelta &+ idleDelta
        } else {
            activeDelta = current.activeTicks
            totalDelta = current.totalTicks
        }
        guard totalDelta > 0 else {
            return 0
        }
        let ratio = (Double(activeDelta) / Double(totalDelta)) * 1000.0
        guard ratio.isFinite, ratio > 0 else {
            return 0
        }
        return UInt16(min(1000, Int(ratio)))
    }

    static func memoryBytes(from sample: HostMemoryPageSample) -> (usedBytes: UInt64, availableBytes: UInt64) {
        let availablePages = saturatingAdd(
            saturatingAdd(sample.freePages, sample.inactivePages),
            saturatingAdd(sample.speculativePages, sample.purgeablePages)
        )
        let usedPages = saturatingAdd(
            saturatingAdd(sample.activePages, sample.wiredPages),
            sample.compressedPages
        )
        let availableBytes = min(sample.totalBytes, saturatingMultiply(availablePages, sample.pageSize))
        let usedBytes = min(sample.totalBytes, saturatingMultiply(usedPages, sample.pageSize))
        return (usedBytes: usedBytes, availableBytes: availableBytes)
    }

    private static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? UInt64.max : value
    }

    private static func saturatingMultiply(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let (value, overflow) = lhs.multipliedReportingOverflow(by: rhs)
        return overflow ? UInt64.max : value
    }
}

protocol HostResourceSampling: Sendable {
    func sampleSnapshot() -> HostResourceSnapshot?
}

struct StaticHostResourceSampler: HostResourceSampling {
    let snapshot: HostResourceSnapshot?

    func sampleSnapshot() -> HostResourceSnapshot? {
        snapshot
    }
}

final class SystemHostResourceSampler: HostResourceSampling {
    private let previousCPU = Mutex<HostCPUTickSample?>(nil)

    func sampleSnapshot() -> HostResourceSnapshot? {
        let cpuSample = readCPUTicks()
        let cpuPermille: UInt16 = if let cpuSample {
            previousCPU.withLock { previous in
                let permille = HostResourceCalculator.cpuUsagePermille(previous: previous, current: cpuSample)
                previous = cpuSample
                return permille
            }
        } else {
            0
        }

        guard let memorySample = readMemorySample() else {
            return nil
        }
        let memory = HostResourceCalculator.memoryBytes(from: memorySample)
        let disk = readDiskBytes()
        let uptimeSeconds = UInt64(max(0, ProcessInfo.processInfo.systemUptime))
        let battery = readInternalBatteryState()

        return try? HostResourceSnapshot(
            cpuUsagePermille: cpuPermille,
            memoryUsedBytes: memory.usedBytes,
            memoryAvailableBytes: memory.availableBytes,
            memoryTotalBytes: memorySample.totalBytes,
            diskAvailableBytes: disk.availableBytes,
            diskTotalBytes: disk.totalBytes,
            uptimeSeconds: uptimeSeconds,
            battery: battery
        )
    }

    private func readCPUTicks() -> HostCPUTickSample? {
        var cpuCount: natural_t = 0
        var infoPointer: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let status = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &infoPointer,
            &infoCount
        )
        guard status == KERN_SUCCESS, let infoPointer, cpuCount > 0 else {
            return nil
        }
        defer {
            let byteCount = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: infoPointer), byteCount)
        }
        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0
        let stride = Int(CPU_STATE_MAX)
        let totalInts = Int(infoCount)
        for core in 0 ..< Int(cpuCount) {
            let base = core * stride
            guard base + Int(CPU_STATE_NICE) < totalInts else {
                break
            }
            user &+= UInt64(UInt32(bitPattern: infoPointer[base + Int(CPU_STATE_USER)]))
            system &+= UInt64(UInt32(bitPattern: infoPointer[base + Int(CPU_STATE_SYSTEM)]))
            idle &+= UInt64(UInt32(bitPattern: infoPointer[base + Int(CPU_STATE_IDLE)]))
            nice &+= UInt64(UInt32(bitPattern: infoPointer[base + Int(CPU_STATE_NICE)]))
        }
        return HostCPUTickSample(user: user, system: system, idle: idle, nice: nice)
    }

    private func readMemorySample() -> HostMemoryPageSample? {
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            return nil
        }
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let status: kern_return_t = withUnsafeMutablePointer(to: &vmStats) { statsPtr in
            statsPtr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard status == KERN_SUCCESS else {
            return nil
        }
        let totalBytes = max(1, ProcessInfo.processInfo.physicalMemory)
        return Self.makeMemorySample(pageSize: UInt64(pageSize), totalBytes: totalBytes, vmStats: vmStats)
    }

    static func makeMemorySample(
        pageSize: UInt64,
        totalBytes: UInt64,
        vmStats: vm_statistics64
    ) -> HostMemoryPageSample {
        let rawFree = UInt64(vmStats.free_count)
        let rawSpeculative = UInt64(vmStats.speculative_count)
        let pureFreePages = rawFree > rawSpeculative ? rawFree - rawSpeculative : 0
        return HostMemoryPageSample(
            pageSize: pageSize,
            totalBytes: totalBytes,
            activePages: UInt64(vmStats.active_count),
            wiredPages: UInt64(vmStats.wire_count),
            compressedPages: UInt64(vmStats.compressor_page_count),
            freePages: pureFreePages,
            inactivePages: UInt64(vmStats.inactive_count),
            speculativePages: rawSpeculative,
            purgeablePages: UInt64(vmStats.purgeable_count)
        )
    }

    private func readDiskBytes() -> (availableBytes: UInt64, totalBytes: UInt64) {
        let rootURL = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]
        guard let values = try? rootURL.resourceValues(forKeys: keys) else {
            return (availableBytes: 0, totalBytes: 1)
        }
        let totalBytes = UInt64(max(1, values.volumeTotalCapacity ?? 1))
        let rawAvailable: Int64 = if let important = values.volumeAvailableCapacityForImportantUsage {
            important
        } else if let standard = values.volumeAvailableCapacity {
            Int64(standard)
        } else {
            0
        }
        let availableBytes = min(totalBytes, UInt64(max(0, rawAvailable)))
        return (availableBytes: availableBytes, totalBytes: totalBytes)
    }

    private func readInternalBatteryState() -> HostBatteryState? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return nil
        }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any],
                let type = description[kIOPSTypeKey as String] as? String,
                type == kIOPSInternalBatteryType as String,
                let current = description[kIOPSCurrentCapacityKey as String] as? Int,
                let maxCapacity = description[kIOPSMaxCapacityKey as String] as? Int,
                maxCapacity > 0
            else {
                continue
            }
            let clampedPercent = min(100, max(0, (current * 100) / maxCapacity))
            let isCharging = (description[kIOPSIsChargingKey as String] as? Bool) ?? false
            return try? HostBatteryState(percent: UInt8(clampedPercent), isCharging: isCharging)
        }
        return nil
    }
}
