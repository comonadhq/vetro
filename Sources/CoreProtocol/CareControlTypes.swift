import Foundation

public enum CareWireLimits {
    public static let maxPayloadBytes = 60 * 1024
    public static let maxPathBytes = 1024
    public static let maxAppNameBytes = 256
    public static let maxBundleIDBytes = 256
    public static let maxPreviewEntries = 4096
    public static let maxSkippedEntries = 1024
    public static let maxAppDescriptors = 2048

    public static func validateNonEmptyPath(_ value: String) throws(ProtocolError) {
        try validateNonEmptyString(value, maxBytes: maxPathBytes, label: "care path")
    }

    public static func validateNonEmptyString(
        _ value: String,
        maxBytes: Int,
        label: String
    ) throws(ProtocolError) {
        guard !value.isEmpty else {
            throw .valueOutOfRange("\(label) must not be empty")
        }
        guard !value.utf8.contains(0) else {
            throw .valueOutOfRange("\(label) must not contain NUL bytes")
        }
        let byteCount = value.utf8.count
        guard byteCount <= maxBytes else {
            throw .valueOutOfRange("\(label) exceeds \(maxBytes) UTF-8 bytes")
        }
    }
}

public enum CareCleanupCategory: UInt8, CaseIterable, Equatable, Sendable {
    case userCaches = 1
    case userLogs = 2
}

public enum CareDenialReason: UInt8, CaseIterable, Error, Equatable, Sendable {
    case outsideAllowlist = 1
    case appContainer = 2
    case appleOwnedPath = 3
    case symlink = 4
    case notRegularFile = 5
    case auditLogProtected = 6
    case permissionDenied = 7
    case systemProtected = 8
    case restrictedBundle = 9
    case vetroHostProtected = 10
    case runningApp = 11
    case notAppBundle = 12
    case disappeared = 13
    case walkTimedOut = 14
    case removalFailed = 15
    case inUse = 16
    case inCloud = 17
    case interrupted = 18
}

public enum CarePreservedDataKind: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case documents = 1
    case containers = 2
    case caches = 3
}

public enum CarePreviewTarget: Equatable, Sendable {
    case cleanup
    case uninstall(bundlePath: String)
}

public struct CleanupPreviewEntry: Equatable, Sendable {
    public let path: String
    public let sizeBytes: UInt64
    public let category: CareCleanupCategory

    public init(path: String, sizeBytes: UInt64, category: CareCleanupCategory) throws(ProtocolError) {
        try CareWireLimits.validateNonEmptyPath(path)
        self.path = path
        self.sizeBytes = sizeBytes
        self.category = category
    }
}

public struct CareSkippedEntry: Equatable, Sendable {
    public let path: String
    public let reason: CareDenialReason

    public init(path: String, reason: CareDenialReason) throws(ProtocolError) {
        try CareWireLimits.validateNonEmptyPath(path)
        self.path = path
        self.reason = reason
    }
}

public struct CleanupPreviewPayload: Equatable, Sendable {
    public let requestID: UUID
    public let previewID: UUID
    public let entries: [CleanupPreviewEntry]
    public let skippedEntries: [CareSkippedEntry]
    public let totalBytes: UInt64
    public let omittedEntryCount: UInt32
    public let omittedSkippedCount: UInt32
    public let didHitTimeLimit: Bool

    public init(
        requestID: UUID,
        previewID: UUID,
        entries: [CleanupPreviewEntry],
        skippedEntries: [CareSkippedEntry],
        totalBytes: UInt64,
        omittedEntryCount: UInt32,
        omittedSkippedCount: UInt32,
        didHitTimeLimit: Bool
    ) throws(ProtocolError) {
        guard entries.count <= CareWireLimits.maxPreviewEntries else {
            throw .valueOutOfRange("cleanup preview entry count exceeds \(CareWireLimits.maxPreviewEntries)")
        }
        guard skippedEntries.count <= CareWireLimits.maxSkippedEntries else {
            throw .valueOutOfRange("cleanup preview skipped count exceeds \(CareWireLimits.maxSkippedEntries)")
        }
        var expectedTotal: UInt64 = 0
        for entry in entries {
            let (next, overflow) = expectedTotal.addingReportingOverflow(entry.sizeBytes)
            guard !overflow else {
                throw .valueOutOfRange("cleanup preview total bytes overflow")
            }
            expectedTotal = next
        }
        guard totalBytes == expectedTotal else {
            throw .valueOutOfRange("cleanup preview totalBytes does not match entry sizes")
        }
        self.requestID = requestID
        self.previewID = previewID
        self.entries = entries
        self.skippedEntries = skippedEntries
        self.totalBytes = totalBytes
        self.omittedEntryCount = omittedEntryCount
        self.omittedSkippedCount = omittedSkippedCount
        self.didHitTimeLimit = didHitTimeLimit
    }
}

public enum CareOperationKind: UInt8, CaseIterable, Equatable, Sendable {
    case cleanup = 1
    case uninstall = 2

    public var confirmAction: CareActionKind {
        switch self {
        case .cleanup: .cleanupConfirm
        case .uninstall: .uninstallConfirm
        }
    }

    public var cancelAction: CareActionKind {
        switch self {
        case .cleanup: .cleanupCancel
        case .uninstall: .uninstallCancel
        }
    }
}

public enum CarePartialSizeReason: UInt8, CaseIterable, Equatable, Sendable {
    case timeLimit = 1
    case unreadableEntries = 2
    case timeLimitAndUnreadableEntries = 3
}

public struct UninstallPreviewPayload: Equatable, Sendable {
    public let requestID: UUID
    public let previewID: UUID
    public let appName: String
    public let bundleID: String?
    public let bundlePath: String
    public let bundleSizeBytes: UInt64
    public let partialSizeReason: CarePartialSizeReason?
    public let preservedData: [CarePreservedDataKind]

    public var isSizeEstimatePartial: Bool {
        partialSizeReason != nil
    }

    public init(
        requestID: UUID,
        previewID: UUID,
        appName: String,
        bundleID: String?,
        bundlePath: String,
        bundleSizeBytes: UInt64,
        partialSizeReason: CarePartialSizeReason? = nil,
        preservedData: [CarePreservedDataKind] = CarePreservedDataKind.allCases
    ) throws(ProtocolError) {
        try CareWireLimits.validateNonEmptyString(appName, maxBytes: CareWireLimits.maxAppNameBytes, label: "app name")
        if let bundleID {
            try CareWireLimits.validateNonEmptyString(
                bundleID,
                maxBytes: CareWireLimits.maxBundleIDBytes,
                label: "bundle ID"
            )
        }
        try CareWireLimits.validateNonEmptyPath(bundlePath)
        guard !preservedData.isEmpty, Set(preservedData).count == preservedData.count else {
            throw .valueOutOfRange("preservedData must be non-empty and unique")
        }
        self.requestID = requestID
        self.previewID = previewID
        self.appName = appName
        self.bundleID = bundleID
        self.bundlePath = bundlePath
        self.bundleSizeBytes = bundleSizeBytes
        self.partialSizeReason = partialSizeReason
        self.preservedData = preservedData
    }
}

public enum CarePreviewPayload: Equatable, Sendable {
    case cleanup(CleanupPreviewPayload)
    case uninstall(UninstallPreviewPayload)

    public var requestID: UUID {
        switch self {
        case let .cleanup(payload): payload.requestID
        case let .uninstall(payload): payload.requestID
        }
    }

    public var previewID: UUID {
        switch self {
        case let .cleanup(payload): payload.previewID
        case let .uninstall(payload): payload.previewID
        }
    }
}

public struct InstalledAppDescriptor: Equatable, Sendable {
    public let name: String
    public let bundleID: String?
    public let bundlePath: String
    public let sizeBytes: UInt64
    public let denialReason: CareDenialReason?

    public var isRemovable: Bool {
        denialReason == nil
    }

    public init(
        name: String,
        bundleID: String?,
        bundlePath: String,
        sizeBytes: UInt64,
        denialReason: CareDenialReason?
    ) throws(ProtocolError) {
        try CareWireLimits.validateNonEmptyString(name, maxBytes: CareWireLimits.maxAppNameBytes, label: "app name")
        if let bundleID {
            try CareWireLimits.validateNonEmptyString(
                bundleID,
                maxBytes: CareWireLimits.maxBundleIDBytes,
                label: "bundle ID"
            )
        }
        try CareWireLimits.validateNonEmptyPath(bundlePath)
        self.name = name
        self.bundleID = bundleID
        self.bundlePath = bundlePath
        self.sizeBytes = sizeBytes
        self.denialReason = denialReason
    }
}

public struct CareAppList: Equatable, Sendable {
    public let requestID: UUID
    public let apps: [InstalledAppDescriptor]
    public let omittedAppCount: UInt32
    public let didHitTimeLimit: Bool

    public init(
        requestID: UUID,
        apps: [InstalledAppDescriptor],
        omittedAppCount: UInt32,
        didHitTimeLimit: Bool
    ) throws(ProtocolError) {
        guard apps.count <= CareWireLimits.maxAppDescriptors else {
            throw .valueOutOfRange("app list count exceeds \(CareWireLimits.maxAppDescriptors)")
        }
        self.requestID = requestID
        self.apps = apps
        self.omittedAppCount = omittedAppCount
        self.didHitTimeLimit = didHitTimeLimit
    }
}

public enum CareActionKind: UInt8, CaseIterable, Equatable, Sendable {
    case listApps = 1
    case cleanupPreview = 2
    case cleanupConfirm = 3
    case cleanupCancel = 4
    case uninstallPreview = 5
    case uninstallConfirm = 6
    case uninstallCancel = 7
}

public enum CareActionStatus: UInt8, CaseIterable, Equatable, Sendable {
    case done = 1
    case partial = 2
    case cancelled = 3
    case refusedViewOnly = 4
    case refusedNotReady = 5
    case refusedStalePreview = 6
    case refusedProtected = 7
    case refusedRunningApp = 8
    case refusedVetroHost = 9
    case refusedPolicy = 10
    case failed = 11
}

public struct CareActionResult: Equatable, Sendable {
    public let requestID: UUID
    public let previewID: UUID?
    public let action: CareActionKind
    public let status: CareActionStatus
    public let removedCount: UInt32
    public let freedBytes: UInt64
    public let skippedEntries: [CareSkippedEntry]
    public let omittedSkippedCount: UInt32

    public var totalSkippedCount: UInt64 {
        UInt64(skippedEntries.count) + UInt64(omittedSkippedCount)
    }

    public init(
        requestID: UUID,
        previewID: UUID?,
        action: CareActionKind,
        status: CareActionStatus,
        removedCount: UInt32 = 0,
        freedBytes: UInt64 = 0,
        skippedEntries: [CareSkippedEntry] = [],
        omittedSkippedCount: UInt32 = 0
    ) throws(ProtocolError) {
        guard skippedEntries.count <= CareWireLimits.maxSkippedEntries else {
            throw .valueOutOfRange("care result skipped count exceeds \(CareWireLimits.maxSkippedEntries)")
        }
        self.requestID = requestID
        self.previewID = previewID
        self.action = action
        self.status = status
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.skippedEntries = skippedEntries
        self.omittedSkippedCount = omittedSkippedCount
    }
}
