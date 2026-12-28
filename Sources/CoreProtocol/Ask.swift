import Foundation

public enum AskWireLimits {
    public static let maxRequestBytes = 512
    public static let maxTypedBytes = 1024
    public static let choiceCount = 1 ... 5
}

public struct AskText: Equatable, Sendable {
    public let value: String

    public init(_ value: String) throws(ProtocolError) {
        let isPlain = !value.unicodeScalars.contains { $0.properties.generalCategory == .control }
        guard !value.allSatisfy(\.isWhitespace), value.utf8.count <= AskWireLimits.maxRequestBytes, isPlain else {
            throw .valueOutOfRange("ask request out of range")
        }
        self.value = value
    }
}

public struct PictureFrame: Equatable, Sendable {
    public static let whole = 65535

    public let x: UInt16
    public let y: UInt16
    public let width: UInt16
    public let height: UInt16

    public init(x: UInt16, y: UInt16, width: UInt16, height: UInt16) throws(ProtocolError) {
        guard width > 0, height > 0, Int(x) + Int(width) <= Self.whole, Int(y) + Int(height) <= Self.whole else {
            throw .valueOutOfRange("picture frame out of range")
        }
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum AskTargetKind: UInt8, CaseIterable, Equatable, Sendable {
    case button = 1
    case link = 2
    case tab = 3
    case onOffSwitch = 4
    case menu = 5
    case field = 6
}

public struct AskTarget: Equatable, Sendable {
    public let name: String
    public let kind: AskTargetKind
    public let frame: PictureFrame
    public let isInWebPage: Bool

    public init(
        name: String,
        kind: AskTargetKind,
        frame: PictureFrame,
        isInWebPage: Bool
    ) throws(ProtocolError) {
        guard !name.isEmpty else {
            throw .valueOutOfRange("ask target with no name")
        }
        try JobText.validate(name, maxBytes: JobWireLimits.maxNameBytes)
        self.name = name
        self.kind = kind
        self.frame = frame
        self.isInWebPage = isInWebPage
    }
}

public enum AskAction: Equatable, Sendable {
    case press
    case turnOn
    case turnOff
    case type(String)

    public var label: String {
        switch self {
        case .press: "press"
        case .turnOn: "turn_on"
        case .turnOff: "turn_off"
        case .type: "type"
        }
    }
}

public struct AskStep: Equatable, Sendable {
    public let app: String
    public let target: AskTarget
    public let action: AskAction
    public let isFoundByAI: Bool

    public init(app: String, target: AskTarget, action: AskAction, isFoundByAI: Bool) throws(ProtocolError) {
        try JobText.validate(app, maxBytes: JobWireLimits.maxNameBytes)
        if case let .type(text) = action {
            guard target.kind == .field, !text.isEmpty, text.utf8.count <= AskWireLimits.maxTypedBytes else {
                throw .valueOutOfRange("ask text out of range")
            }
        }
        self.app = app
        self.target = target
        self.action = action
        self.isFoundByAI = isFoundByAI
    }
}

public enum AskRequest: Equatable, Sendable {
    case start(AskText)
    case locate(AskText)
    case choose(UInt8)
    case text(String)
    case alive
    case stop
}

public enum AskEnd: Equatable, Sendable {
    case done
    case unconfirmed
    case denied
    case stopped
    case changed
    case nothingFound
    case unclear
    case alreadySet
    case forYourFinger(AskTarget, isFoundByAI: Bool)
    case turnedOff
    case protectedApp
    case noWindow
    case notInPicture
    case modelNotOnThisMac
    case modelTurnedOff
    case modelNotReady
    case otherLanguage
    case modelRefused
    case fingerTookOver
    case otherRequestOpen
    case lost
    case failed
    case blocked(InputBlockReason)
}

public enum AskState: Equatable, Sendable {
    case looking
    case choose([AskTarget])
    case needsText(AskTarget)
    case proposed
    case ended(AskEnd)
}
