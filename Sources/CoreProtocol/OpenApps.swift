import Foundation

public enum OpenAppWireLimits {
    public static let maxApps = 100
}

public struct OpenApp: Equatable, Identifiable, Sendable {
    public let processID: Int32
    public let name: String
    public let bundleID: String?
    public let memoryBytes: UInt64
    public let canQuit: Bool

    public var id: Int32 {
        processID
    }

    public init(
        processID: Int32,
        name: String,
        bundleID: String?,
        memoryBytes: UInt64,
        canQuit: Bool
    ) throws(ProtocolError) {
        guard processID > 0 else {
            throw .valueOutOfRange("open app process ID out of range")
        }
        try CareWireLimits.validateNonEmptyString(name, maxBytes: CareWireLimits.maxAppNameBytes, label: "app name")
        if let bundleID {
            try CareWireLimits.validateNonEmptyString(
                bundleID,
                maxBytes: CareWireLimits.maxBundleIDBytes,
                label: "bundle ID"
            )
        }
        self.processID = processID
        self.name = name
        self.bundleID = bundleID
        self.memoryBytes = memoryBytes
        self.canQuit = canQuit
    }
}

public struct OpenAppList: Equatable, Sendable {
    public let apps: [OpenApp]

    public init(_ apps: [OpenApp]) throws(ProtocolError) {
        guard apps.count <= OpenAppWireLimits.maxApps else {
            throw .valueOutOfRange("too many open apps")
        }
        guard Set(apps.map(\.processID)).count == apps.count else {
            throw .valueOutOfRange("open apps repeat a process")
        }
        self.apps = apps
    }
}

public enum OpenAppQuitOutcome: UInt8, CaseIterable, Equatable, Sendable {
    case quit = 1
    case stillOpen = 2
    case notInTheList = 3
    case cannotQuit = 4
}

public enum OpenAppsMessage: Equatable, Sendable {
    case list(requestID: UUID)
    case apps(requestID: UUID, OpenAppList)
    case quit(requestID: UUID, processID: Int32)
    case quitResult(requestID: UUID, OpenAppQuitOutcome)
    case refused(requestID: UUID, CareActionStatus)

    public var isFromClient: Bool {
        switch self {
        case .list, .quit: true
        case .apps, .quitResult, .refused: false
        }
    }
}
