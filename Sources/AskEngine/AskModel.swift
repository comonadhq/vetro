public enum AskModelState: Equatable, Sendable {
    case ready
    case notOnThisMac
    case turnedOff
    case notReady
    case otherLanguage
}

public enum AskModelFailure: Error, Equatable, Sendable {
    case refused
    case tooLong
    case failed
}

public protocol AskModel: Sendable {
    var state: AskModelState { get }

    func pick(from names: [String], for request: String, in app: String) async throws(AskModelFailure) -> String?
}
