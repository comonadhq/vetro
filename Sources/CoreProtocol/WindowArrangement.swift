import Foundation

public enum WindowBoardLimits {
    public static let maxWindows = 64
    public static let nearPoints = 2.0
}

public enum TwoWindowSplit: Equatable, Sendable {
    case sideBySide
    case stacked

    public init(width: Double, height: Double) {
        self = width >= height ? .sideBySide : .stacked
    }
}

public struct BoardWindow: Equatable, Sendable {
    public let window: WindowDescriptor
    public let displayID: UInt32

    public init(window: WindowDescriptor, displayID: UInt32) {
        self.window = window
        self.displayID = displayID
    }
}

public enum WindowLayout: Equatable, Sendable {
    case none
    case one(UInt32)
    case two(UInt32, UInt32)
}

public struct WindowBoard: Equatable, Sendable {
    public let revision: UInt64
    public let layout: WindowLayout
    public let windows: [BoardWindow]

    public init(revision: UInt64, layout: WindowLayout, windows: [BoardWindow]) throws(ProtocolError) {
        guard revision > 0 else {
            throw .valueOutOfRange("window board revision must be positive")
        }
        guard windows.count <= WindowBoardLimits.maxWindows else {
            throw .valueOutOfRange("window board exceeds \(WindowBoardLimits.maxWindows) windows")
        }
        self.revision = revision
        self.layout = layout
        self.windows = windows
    }
}

public enum WindowBoardAnswer: Equatable, Sendable {
    case board(WindowBoard)
    case blocked(InputBlockReason)
}

public enum WindowArrangement: Equatable, Sendable {
    case one(WindowIdentity)
    case two(WindowIdentity, WindowIdentity)
    case bringHere(WindowIdentity)

    public var windows: [WindowIdentity] {
        switch self {
        case let .one(window), let .bringHere(window): [window]
        case let .two(first, second): [first, second]
        }
    }
}

public enum WindowRefusal: UInt8, CaseIterable, Equatable, Sendable {
    case cannotMove = 1
    case notAllowed = 2
    case notResponding = 3
    case tooLarge = 4
    case windowGone = 5
}

public enum WindowArrangeOutcome: Equatable, Sendable {
    case done
    case refused(WindowRefusal, windowID: UInt32)
    case displayGone
    case blocked(InputBlockReason)
}

public enum WindowsMessage: Equatable, Sendable {
    case list(requestID: UUID)
    case listed(requestID: UUID, WindowBoardAnswer)
    case arrange(requestID: UUID, displayID: UInt32, WindowArrangement)
    case arranged(requestID: UUID, WindowArrangeOutcome)

    case icons(requestID: UUID, WindowIconRequest)
    case icon(requestID: UUID, WindowIcon)

    public var isFromClient: Bool {
        switch self {
        case .list, .arrange, .icons: true
        case .listed, .arranged, .icon: false
        }
    }
}
