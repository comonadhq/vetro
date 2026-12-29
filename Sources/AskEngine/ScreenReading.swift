import CoreProtocol

public struct ScreenControl: Equatable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let kind: AskTargetKind
    public let isOn: Bool?
    public let isInWebPage: Bool
    public let isMadeByPage: Bool
    public let isRadio: Bool

    public init(
        id: Int,
        name: String,
        kind: AskTargetKind,
        isOn: Bool? = nil,
        isInWebPage: Bool = false,
        isMadeByPage: Bool = false,
        isRadio: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isOn = isOn
        self.isInWebPage = isInWebPage
        self.isMadeByPage = isMadeByPage
        self.isRadio = isRadio
    }
}

public struct ScreenReading: Equatable, Sendable {
    public let app: MenuApp
    public let controls: [ScreenControl]
    public let isQuestion: Bool
    public let hasWebContent: Bool
    public let isComplete: Bool

    public init(
        app: MenuApp,
        controls: [ScreenControl],
        isQuestion: Bool = false,
        hasWebContent: Bool = false,
        isComplete: Bool = true
    ) {
        self.app = app
        self.controls = controls
        self.isQuestion = isQuestion
        self.hasWebContent = hasWebContent
        self.isComplete = isComplete
    }
}
