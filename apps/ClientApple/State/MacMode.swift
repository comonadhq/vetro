import SwiftUI

enum MacMode: String, CaseIterable, Sendable {
    case gamepad
    case pencil
    case simulatorFingers

    var function: VetroFunction {
        switch self {
        case .gamepad: .gamepad
        case .pencil: .pencil
        case .simulatorFingers: .simulatorFingers
        }
    }
}

enum HintTopic: Hashable, Sendable {
    case tool(ScreenTool)
    case mode(MacMode)

    init?(storedName: String) {
        if let tool = ScreenTool(rawValue: storedName) {
            self = .tool(tool)
        } else if let mode = MacMode(rawValue: storedName) {
            self = .mode(mode)
        } else {
            return nil
        }
    }

    var storedName: String {
        switch self {
        case let .tool(tool): tool.rawValue
        case let .mode(mode): mode.rawValue
        }
    }

    var sentence: LocalizedStringResource {
        switch self {
        case let .tool(tool): tool.hint
        case let .mode(mode): mode.function.sentence
        }
    }

    var systemImage: String {
        switch self {
        case let .tool(tool): tool.systemImage
        case let .mode(mode): mode.function.glyph.systemImage
        }
    }
}

extension WorkspaceStore {
    func works(_ mode: MacMode) -> Bool {
        switch mode {
        case .gamepad: playsWithGamepad
        case .pencil: drawsWithPencil
        case .simulatorFingers: usesSimulatorFingers
        }
    }
}
