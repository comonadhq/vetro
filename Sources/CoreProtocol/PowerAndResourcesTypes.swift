import Foundation

public enum RevokeSessionReason: UInt8, CaseIterable, Equatable, Sendable {
    case peerRevoked = 1
    case hostSleeping = 2
    case hostStopped = 3
    case sessionPreempted = 4
    case policyDenied = 5
    case hostUpdating = 6
    case hostQuit = 7

    public var label: String {
        switch self {
        case .peerRevoked:
            "peerRevoked"
        case .hostSleeping:
            "hostSleeping"
        case .hostStopped:
            "hostStopped"
        case .sessionPreempted:
            "sessionPreempted"
        case .policyDenied:
            "policyDenied"
        case .hostUpdating:
            "hostUpdating"
        case .hostQuit:
            "hostQuit"
        }
    }

    var requiredFeature: ProtocolFeatureSet? {
        switch self {
        case .hostUpdating: .hostRemoteUpdate
        case .hostQuit: .quitReason
        case .peerRevoked, .hostSleeping, .hostStopped, .sessionPreempted, .policyDenied: nil
        }
    }

    public func wireReason(for negotiatedFeatures: ProtocolFeatureSet?) -> Self {
        guard let requiredFeature, negotiatedFeatures?.contains(requiredFeature) != true else {
            return self
        }
        return .hostStopped
    }
}

public enum PowerActionKind: UInt8, CaseIterable, Equatable, Sendable {
    case lock = 1
    case sleep = 2
}

public enum PowerActionStatus: UInt8, CaseIterable, Equatable, Sendable {
    case done = 1
    case refusedViewOnly = 2
    case refusedNotReady = 3
    case failed = 4
}

public struct PowerActionResult: Equatable, Sendable {
    public let requestID: UUID
    public let action: PowerActionKind
    public let status: PowerActionStatus

    public init(requestID: UUID, action: PowerActionKind, status: PowerActionStatus) {
        self.requestID = requestID
        self.action = action
        self.status = status
    }
}

public struct HostBatteryState: Equatable, Sendable {
    public static let maxPercent: UInt8 = 100

    public let percent: UInt8
    public let isCharging: Bool

    public init(percent: UInt8, isCharging: Bool) throws(ProtocolError) {
        guard percent <= Self.maxPercent else {
            throw .valueOutOfRange("battery percent \(percent) exceeds \(Self.maxPercent)")
        }
        self.percent = percent
        self.isCharging = isCharging
    }
}

public struct HostResourceSnapshot: Equatable, Sendable {
    public static let maxCPUPermille: UInt16 = 1000

    public let cpuUsagePermille: UInt16
    public let memoryUsedBytes: UInt64
    public let memoryAvailableBytes: UInt64
    public let memoryTotalBytes: UInt64
    public let diskAvailableBytes: UInt64
    public let diskTotalBytes: UInt64
    public let uptimeSeconds: UInt64
    public let battery: HostBatteryState?

    public init(
        cpuUsagePermille: UInt16,
        memoryUsedBytes: UInt64,
        memoryAvailableBytes: UInt64,
        memoryTotalBytes: UInt64,
        diskAvailableBytes: UInt64,
        diskTotalBytes: UInt64,
        uptimeSeconds: UInt64,
        battery: HostBatteryState?
    ) throws(ProtocolError) {
        guard cpuUsagePermille <= Self.maxCPUPermille else {
            throw .valueOutOfRange("cpuUsagePermille \(cpuUsagePermille) exceeds \(Self.maxCPUPermille)")
        }
        guard memoryTotalBytes > 0 else {
            throw .valueOutOfRange("memoryTotalBytes must be positive")
        }
        guard memoryUsedBytes <= memoryTotalBytes else {
            throw .valueOutOfRange("memoryUsedBytes exceeds memoryTotalBytes")
        }
        guard memoryAvailableBytes <= memoryTotalBytes else {
            throw .valueOutOfRange("memoryAvailableBytes exceeds memoryTotalBytes")
        }
        guard diskTotalBytes > 0 else {
            throw .valueOutOfRange("diskTotalBytes must be positive")
        }
        guard diskAvailableBytes <= diskTotalBytes else {
            throw .valueOutOfRange("diskAvailableBytes exceeds diskTotalBytes")
        }
        self.cpuUsagePermille = cpuUsagePermille
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryAvailableBytes = memoryAvailableBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.diskAvailableBytes = diskAvailableBytes
        self.diskTotalBytes = diskTotalBytes
        self.uptimeSeconds = uptimeSeconds
        self.battery = battery
    }
}
