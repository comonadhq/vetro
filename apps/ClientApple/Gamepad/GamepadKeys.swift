import CoreProtocol

enum GamepadPart: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case moveUp
    case moveDown
    case moveLeft
    case moveRight
    case up
    case down
    case left
    case right
    case a
    case b
    case x
    case y
    case leftShoulder
    case rightShoulder
    case leftTrigger
    case rightTrigger
    case leftStick
    case rightStick
    case options
    case menu
}

enum GameKey: Hashable, Sendable {
    case key(UInt16)
    case mouse(MouseButton)
}

extension GameKey: Codable {
    private struct Stored: Codable {
        var key: UInt16?
        var mouse: UInt8?
    }

    init(from decoder: any Decoder) throws {
        let stored = try Stored(from: decoder)
        if let key = stored.key {
            self = .key(key)
        } else if let button = stored.mouse.flatMap(MouseButton.init(rawValue:)) {
            self = .mouse(button)
        } else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "no key and no mouse button"
            ))
        }
    }

    func encode(to encoder: any Encoder) throws {
        let stored = switch self {
        case let .key(key): Stored(key: key)
        case let .mouse(button): Stored(mouse: button.rawValue)
        }
        try stored.encode(to: encoder)
    }
}

struct GamepadKeys: Equatable, Sendable {
    static let press = 0.35
    static let release = 0.25

    static let standard: [GamepadPart: GameKey] = [
        .moveUp: .key(MacKeycodeMap.keyW),
        .moveDown: .key(MacKeycodeMap.keyS),
        .moveLeft: .key(MacKeycodeMap.keyA),
        .moveRight: .key(MacKeycodeMap.keyD),
        .up: .key(MacKeycodeMap.upArrow),
        .down: .key(MacKeycodeMap.downArrow),
        .left: .key(MacKeycodeMap.leftArrow),
        .right: .key(MacKeycodeMap.rightArrow),
        .a: .key(MacKeycodeMap.space),
        .b: .key(MacKeycodeMap.keyC),
        .x: .key(MacKeycodeMap.keyR),
        .y: .key(MacKeycodeMap.keyE),
        .leftShoulder: .key(MacKeycodeMap.keyQ),
        .rightShoulder: .key(MacKeycodeMap.keyF),
        .leftTrigger: .mouse(.right),
        .rightTrigger: .mouse(.left),
        .leftStick: .key(MacKeycodeMap.shift),
        .rightStick: .key(MacKeycodeMap.keyV),
        .options: .key(MacKeycodeMap.tab),
        .menu: .key(MacKeycodeMap.escape)
    ]

    private static let buttons: [(GamepadButtons, GamepadPart)] = [
        (.a, .a), (.b, .b), (.x, .x), (.y, .y),
        (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder),
        (.leftStick, .leftStick), (.rightStick, .rightStick),
        (.menu, .menu), (.options, .options),
        (.up, .up), (.down, .down), (.left, .left), (.right, .right)
    ]

    private(set) var pressed: Set<GamepadPart>

    init(pressed: Set<GamepadPart> = []) {
        self.pressed = pressed
    }

    mutating func press(_ state: GamepadState) {
        let shares: [(GamepadPart, Double)] = [
            (.moveUp, state.leftStick.up), (.moveDown, -state.leftStick.up),
            (.moveLeft, -state.leftStick.right), (.moveRight, state.leftStick.right),
            (.leftTrigger, Double(state.leftTrigger) / 255), (.rightTrigger, Double(state.rightTrigger) / 255)
        ]
        let held = shares.filter { part, share in share >= (pressed.contains(part) ? Self.release : Self.press) }
        pressed = Set(held.map(\.0) + Self.buttons.filter { state.buttons.contains($0.0) }.map(\.1))
    }
}
