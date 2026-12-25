import Foundation

public enum CleanupWireLimits {
    public static let maxItemsPerGroup = 500
    public static let maxLabelBytes = 256
    public static let maxKeptPerGroup = 100
}

public enum CleanupEnding: Equatable, Sendable {
    case deleted
    case movedToTrash
}

public enum CleanupGroupKind: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case cachesAndLogs = 1
    case buildData = 2
    case packageCaches = 3
    case deviceSupport = 4
    case simulators = 5
    case trash = 6
    case oldInstallers = 7
    case appLeftovers = 8
    case otherCaches = 10
    case largeFiles = 9

    public var ending: CleanupEnding {
        switch self {
        case .cachesAndLogs, .buildData, .packageCaches, .deviceSupport, .simulators, .trash: .deleted
        case .oldInstallers, .appLeftovers, .otherCaches, .largeFiles: .movedToTrash
        }
    }

    public var appsMakeItAgain: Bool {
        switch self {
        case .cachesAndLogs, .buildData, .packageCaches: true
        case .deviceSupport, .simulators, .trash, .oldInstallers, .appLeftovers, .otherCaches, .largeFiles: false
        }
    }
}

public struct CleanupItem: Equatable, Sendable {
    public let path: String
    public let label: String?
    public let sizeBytes: UInt64
    public let isSizePartial: Bool
    public let changedAtSeconds: UInt64
    public let fingerprint: UInt64

    public init(
        path: String,
        label: String? = nil,
        sizeBytes: UInt64,
        isSizePartial: Bool = false,
        changedAtSeconds: UInt64,
        fingerprint: UInt64
    ) throws(ProtocolError) {
        try CareWireLimits.validateNonEmptyPath(path)
        if let label {
            try CareWireLimits.validateNonEmptyString(
                label,
                maxBytes: CleanupWireLimits.maxLabelBytes,
                label: "cleanup item label"
            )
        }
        self.path = path
        self.label = label
        self.sizeBytes = sizeBytes
        self.isSizePartial = isSizePartial
        self.changedAtSeconds = changedAtSeconds
        self.fingerprint = fingerprint
    }
}

public struct CleanupFindings: Equatable, Sendable {
    public let items: [CleanupItem]
    public let unlistedCount: UInt32
    public let unlistedBytes: UInt64
    public let skipped: [CareSkippedEntry]
    public let unlistedSkippedCount: UInt32
    public let didStopEarly: Bool

    public init(
        items: [CleanupItem],
        unlistedCount: UInt32 = 0,
        unlistedBytes: UInt64 = 0,
        skipped: [CareSkippedEntry] = [],
        unlistedSkippedCount: UInt32 = 0,
        didStopEarly: Bool = false
    ) throws(ProtocolError) {
        guard items.count <= CleanupWireLimits.maxItemsPerGroup else {
            throw .valueOutOfRange("too many cleanup items")
        }
        guard skipped.count <= CareWireLimits.maxSkippedEntries else {
            throw .valueOutOfRange("too many skipped cleanup items")
        }
        guard Set(items.map(\.path)).count == items.count else {
            throw .valueOutOfRange("cleanup items repeat a path")
        }
        self.items = items
        self.unlistedCount = unlistedCount
        self.unlistedBytes = unlistedBytes
        self.skipped = skipped
        self.unlistedSkippedCount = unlistedSkippedCount
        self.didStopEarly = didStopEarly
    }
}

public enum CleanupGroupContent: Equatable, Sendable {
    case found(CleanupFindings)
    case needsFullDiskAccess
}

public struct CleanupGroup: Equatable, Sendable {
    public let kind: CleanupGroupKind
    public let content: CleanupGroupContent

    public init(kind: CleanupGroupKind, content: CleanupGroupContent) {
        self.kind = kind
        self.content = content
    }
}

public struct CleanupDiskSpace: Equatable, Sendable {
    public let availableBytes: UInt64
    public let totalBytes: UInt64

    public init(availableBytes: UInt64, totalBytes: UInt64) throws(ProtocolError) {
        guard availableBytes <= totalBytes else {
            throw .valueOutOfRange("available disk space exceeds the total")
        }
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
    }
}

public enum CleanupScanEvent: Equatable, Sendable {
    case measuring(CleanupGroupKind, foundBytes: UInt64)
    case group(CleanupGroup)
    case ready(previewID: UUID, disk: CleanupDiskSpace)
}

public struct CleanupChoice: Equatable, Sendable {
    public let kind: CleanupGroupKind
    public let itemIndexes: [UInt16]

    public init(kind: CleanupGroupKind, itemIndexes: [UInt16]) throws(ProtocolError) {
        guard !itemIndexes.isEmpty,
              zip(itemIndexes, itemIndexes.dropFirst()).allSatisfy({ $0 < $1 }),
              itemIndexes.allSatisfy({ $0 < CleanupWireLimits.maxItemsPerGroup })
        else {
            throw .valueOutOfRange("cleanup choice indexes out of range")
        }
        self.kind = kind
        self.itemIndexes = itemIndexes
    }
}

public struct CleanupSelection: Equatable, Sendable {
    public let choices: [CleanupChoice]

    public init(_ choices: [CleanupChoice]) throws(ProtocolError) {
        guard !choices.isEmpty, Set(choices.map(\.kind)).count == choices.count else {
            throw .valueOutOfRange("cleanup selection is empty or repeats a group")
        }
        self.choices = choices
    }

    public var itemCount: Int {
        choices.reduce(0) { $0 + $1.itemIndexes.count }
    }
}

public struct CleanupProgress: Equatable, Sendable {
    public let kind: CleanupGroupKind
    public let doneItems: UInt32
    public let totalItems: UInt32
    public let removedBytes: UInt64

    public init(
        kind: CleanupGroupKind,
        doneItems: UInt32,
        totalItems: UInt32,
        removedBytes: UInt64
    ) throws(ProtocolError) {
        guard doneItems <= totalItems else {
            throw .valueOutOfRange("cleanup progress exceeds the total")
        }
        self.kind = kind
        self.doneItems = doneItems
        self.totalItems = totalItems
        self.removedBytes = removedBytes
    }
}

public enum CleanupEnd: UInt8, CaseIterable, Equatable, Sendable {
    case finished = 1
    case stoppedByPerson = 2
    case lostControl = 3
    case auditFailed = 4
}

public struct CleanupGroupResult: Equatable, Sendable {
    public let kind: CleanupGroupKind
    public let removedCount: UInt32
    public let removedBytes: UInt64
    public let kept: [CareSkippedEntry]
    public let unlistedKeptCount: UInt32

    public init(
        kind: CleanupGroupKind,
        removedCount: UInt32,
        removedBytes: UInt64,
        kept: [CareSkippedEntry] = [],
        unlistedKeptCount: UInt32 = 0
    ) throws(ProtocolError) {
        guard kept.count <= CleanupWireLimits.maxKeptPerGroup else {
            throw .valueOutOfRange("too many kept cleanup items")
        }
        self.kind = kind
        self.removedCount = removedCount
        self.removedBytes = removedBytes
        self.kept = kept
        self.unlistedKeptCount = unlistedKeptCount
    }

    public var keptCount: Int {
        kept.count + Int(unlistedKeptCount)
    }
}

public struct CleanupResult: Equatable, Sendable {
    public let previewID: UUID
    public let end: CleanupEnd
    public let groups: [CleanupGroupResult]
    public let diskBefore: CleanupDiskSpace
    public let diskAfter: CleanupDiskSpace

    public init(
        previewID: UUID,
        end: CleanupEnd,
        groups: [CleanupGroupResult],
        diskBefore: CleanupDiskSpace,
        diskAfter: CleanupDiskSpace
    ) throws(ProtocolError) {
        guard Set(groups.map(\.kind)).count == groups.count else {
            throw .valueOutOfRange("cleanup result repeats a group")
        }
        self.previewID = previewID
        self.end = end
        self.groups = groups
        self.diskBefore = diskBefore
        self.diskAfter = diskAfter
    }
}

public enum CleanupMessage: Equatable, Sendable {
    case scan(requestID: UUID)
    case scanEvent(requestID: UUID, CleanupScanEvent)
    case clean(requestID: UUID, previewID: UUID, CleanupSelection)
    case progress(requestID: UUID, CleanupProgress)
    case result(requestID: UUID, CleanupResult)
    case stop(requestID: UUID)
    case cancel(requestID: UUID)
    case refused(requestID: UUID, CareActionStatus)

    public var isFromClient: Bool {
        switch self {
        case .scan, .clean, .stop, .cancel: true
        case .scanEvent, .progress, .result, .refused: false
        }
    }
}
