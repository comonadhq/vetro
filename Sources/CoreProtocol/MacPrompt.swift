public enum MacPrompt: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case password = 1
    case touchID = 2
    case question = 3
}
