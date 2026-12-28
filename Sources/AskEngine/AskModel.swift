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

public enum AskSelection: Sendable {
    case control, plan, evidence
}

public protocol AskModel: Sendable {
    var state: AskModelState { get }

    func pick(from names: [String], for request: String, in app: String) async throws(AskModelFailure) -> String?

    func select(
        _ purpose: AskSelection,
        from names: [String],
        for request: String,
        in app: String
    ) async throws(AskModelFailure) -> String?
}

public extension AskModel {
    func select(
        _: AskSelection,
        from names: [String],
        for request: String,
        in app: String
    ) async throws(AskModelFailure) -> String? {
        try await pick(from: names, for: request, in: app)
    }
}
