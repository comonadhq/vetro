import Foundation

enum ProbeCommand: Equatable {
    case readLayout
    case watch(seconds: Int)
    case changeDisplays
    case layoutForAProgram
    case returnLayout
    case standInHost

    init?(arguments: [String]) {
        switch arguments {
        case []: self = .readLayout
        case ["--change-displays"]: self = .changeDisplays
        case ["layout"]: self = .layoutForAProgram
        case ["return-layout"]: self = .returnLayout
        case ["stand-in-host"]: self = .standInHost
        default:
            guard arguments.count == 2, arguments[0] == "--watch", let seconds = Int(arguments[1]),
                  1 ... 600 ~= seconds
            else {
                return nil
            }
            self = .watch(seconds: seconds)
        }
    }

    static let help = """
    probe-only-this-display.sh                    prints the screens and changes nothing
    probe-only-this-display.sh --watch 120        prints each change of the screens for 120 seconds
    probe-only-this-display.sh --change-displays  makes the report and changes the screens for some minutes
    """
}

enum ChangePermission: Equatable {
    case granted
    case needsATerminal
    case hostIsRunning
    case wrongWord

    static let word = "change"

    static func check(isTerminal: Bool, isHostRunning: Bool, typedWord: () -> String?) -> Self {
        guard isTerminal else {
            return .needsATerminal
        }
        guard !isHostRunning else {
            return .hostIsRunning
        }
        return typedWord() == word ? .granted : .wrongWord
    }

    var refusal: String? {
        switch self {
        case .granted: nil
        case .needsATerminal: "Run this command by hand in Terminal."
        case .hostIsRunning: "Quit Vetro for Mac first."
        case .wrongWord: "Nothing changed, because the word was not \"\(Self.word)\"."
        }
    }
}
