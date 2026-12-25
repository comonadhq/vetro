import CoreProtocol

public struct ScreenControl: Equatable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let kind: AskTargetKind
    public let isOn: Bool?
    public let isInWebPage: Bool

    public init(id: Int, name: String, kind: AskTargetKind, isOn: Bool? = nil, isInWebPage: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isOn = isOn
        self.isInWebPage = isInWebPage
    }
}

public struct ScreenReading: Equatable, Sendable {
    public let app: MenuApp
    public let controls: [ScreenControl]
    public let questionText: String?
    public let canHideQuestion: Bool
    public let isComplete: Bool

    public init(
        app: MenuApp,
        controls: [ScreenControl],
        questionText: String? = nil,
        canHideQuestion: Bool = false,
        isComplete: Bool = true
    ) {
        self.app = app
        self.controls = controls
        self.questionText = questionText
        self.canHideQuestion = canHideQuestion
        self.isComplete = isComplete
    }
}
