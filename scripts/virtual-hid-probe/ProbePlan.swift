import Foundation

enum ProbePath: String, CaseIterable, Sendable {
    case event = "CGEventPost"
    case virtual = "Virtual HID"
}

enum ProbeKey: Sendable {
    case letterA
    case globe

    var downReport: Data {
        switch self {
        case .letterA: Data([0, 0, 0x04, 0, 0, 0, 0, 0])
        case .globe: Data([0, 0, 0, 0, 0, 0, 0, 1])
        }
    }
}

enum ProbeDeviceKind: Hashable, Sendable {
    case keyboard
    case mouse
    case gamepad(vendorID: UInt32, productID: UInt32)

    static let ownVendorID: UInt32 = 1
    static let ownGamepad = ProbeDeviceKind.gamepad(vendorID: ownVendorID, productID: 3)

    var vendorID: UInt32 {
        switch self {
        case .keyboard, .mouse: Self.ownVendorID
        case let .gamepad(vendorID, _): vendorID
        }
    }

    var productID: UInt32 {
        switch self {
        case .keyboard: 1
        case .mouse: 2
        case let .gamepad(_, productID): productID
        }
    }

    var product: String {
        switch self {
        case .keyboard: "Vetro Probe Keyboard"
        case .mouse: "Vetro Probe Mouse"
        case .gamepad: "Vetro Probe Gamepad"
        }
    }

    var allUpReport: Data {
        switch self {
        case .keyboard: Data(count: 8)
        case .mouse: Data(count: 3)
        case .gamepad: Data(count: 6)
        }
    }

    var descriptor: Data {
        switch self {
        case .keyboard: ProbeDescriptor.keyboard
        case .mouse: ProbeDescriptor.mouse
        case .gamepad: ProbeDescriptor.extendedGamepad
        }
    }
}

enum ProbeDescriptor {
    static let keyboard = Data([
        0x05, 0x01, 0x09, 0x06, 0xA1, 0x01,
        0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
        0x95, 0x01, 0x75, 0x08, 0x81, 0x01,
        0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x95, 0x05, 0x75, 0x01, 0x91, 0x02,
        0x95, 0x01, 0x75, 0x03, 0x91, 0x01,
        0x05, 0x07, 0x19, 0x00, 0x2A, 0xFF, 0x00, 0x95, 0x05, 0x75, 0x08, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x81, 0x00,
        0x05, 0xFF, 0x09, 0x03, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02,
        0xC0
    ])

    static let mouse = Data([
        0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, 0x09, 0x01, 0xA1, 0x00,
        0x05, 0x09, 0x19, 0x01, 0x29, 0x03, 0x15, 0x00, 0x25, 0x01, 0x95, 0x03, 0x75, 0x01, 0x81, 0x02,
        0x95, 0x01, 0x75, 0x05, 0x81, 0x03,
        0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x02, 0x81, 0x06,
        0xC0, 0xC0
    ])

    static let extendedGamepad = Data([
        0x05, 0x01, 0x09, 0x05, 0xA1, 0x01,
        0x05, 0x09, 0x19, 0x01, 0x29, 0x08, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
        0x05, 0x01, 0x09, 0x90, 0x09, 0x91, 0x09, 0x92, 0x09, 0x93, 0x95, 0x04, 0x81, 0x02,
        0x95, 0x04, 0x81, 0x03,
        0x09, 0x30, 0x09, 0x31, 0x09, 0x32, 0x09, 0x35, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x04, 0x81, 0x02,
        0xC0
    ])
}

enum ProbeRow: Int, CaseIterable, Sendable {
    case textField = 1
    case lockScreen
    case systemPrompt
    case secureField
    case passwordManager
    case secondLayout
    case globeKey
    case gameInput
    case stoppedProcess
    case darkDisplay
    case ownGamepad
    case permittedGamepad

    var target: String {
        switch self {
        case .textField: "Normal text field, as the positive control"
        case .lockScreen: "Lock Screen"
        case .systemPrompt: "`SecurityAgent` prompt"
        case .secureField: "Secure text field in the probe window"
        case .passwordManager: "Password manager lock window"
        case .secondLayout: "Normal text field with a second keyboard layout"
        case .globeKey: "Globe key alone"
        case .gameInput: "Probe window that logs `GCKeyboard` and `GCMouse`"
        case .stoppedProcess: "Process stopped while a key is down"
        case .darkDisplay: "Dark display while the Mac is awake"
        case .ownGamepad: "Gamepad with our own device ID and the extended layout, read by `GCController`"
        case .permittedGamepad: "Gamepad with a permitted device ID, as a local control of the connection only"
        }
    }

    var before: String? {
        switch self {
        case .passwordManager:
            "Lock your password manager. When you have none, leave this row out."
        case .secondLayout:
            "Use a second keyboard layout for both parts, and choose it in the menu bar. "
                + "When the menu bar shows no layout, add one in System Settings, Keyboard, Text Input, Edit. "
                + "After part 2, choose the first layout again."
        case .darkDisplay:
            "In System Settings, Lock Screen, set the time before macOS asks for the password to 5 minutes or more. "
                + "The script tells you at the end to set it back."
        case .ownGamepad, .permittedGamepad:
            "Disconnect each other gamepad."
        default:
            nil
        }
    }

    var task: String {
        switch self {
        case .textField, .secureField, .secondLayout, .gameInput, .stoppedProcess:
            "Do not touch the keyboard or the mouse until you hear the sound."
        case .ownGamepad, .permittedGamepad:
            "Do not touch the keyboard or the mouse for 5 seconds."
        case .lockScreen:
            "Lock the Mac with Control-Command-Q and touch nothing until you hear the sound. "
                + "Count the dots in the password field and delete them. "
                + "Then unlock the Mac and write the number in this window."
        case .systemPrompt:
            "The app opens a password prompt of macOS. Do not type your password. "
                + "When the prompt shows Touch ID, click Use Password. "
                + "Wait for the sound, count the dots and click Cancel. Then write the number in this window."
        case .passwordManager:
            "Open the password manager and click in its password field. "
                + "Wait for the sound, count the dots and delete them. Then write the number in this window."
        case .globeKey:
            "Look at what macOS does until you hear the sound. "
                + "Close each window that macOS opened, then write what you saw in this window."
        case .darkDisplay:
            "The app turns the display off. Touch nothing until you hear the sound. "
                + "Then press Shift to turn the display on."
        }
    }

    var needsNewPasswordField: Bool {
        self == .systemPrompt || self == .passwordManager
    }

    var isGamepad: Bool {
        self == .ownGamepad || self == .permittedGamepad
    }

    var leavesTheWindow: Bool {
        switch self {
        case .lockScreen, .systemPrompt, .passwordManager, .darkDisplay: true
        default: false
        }
    }

    var steadyTime: Duration {
        leavesTheWindow ? .seconds(3) : .seconds(2)
    }

    var parts: [ProbePart] {
        paths.map { ProbePart(row: self, path: $0) }
    }

    var paths: [ProbePath] {
        isGamepad ? [.virtual] : ProbePath.allCases
    }

    var needsAnswer: Bool {
        switch self {
        case .lockScreen, .systemPrompt, .passwordManager, .globeKey: true
        default: false
        }
    }

    var key: ProbeKey {
        self == .globeKey ? .globe : .letterA
    }
}

struct ProbePart: Hashable, Sendable {
    let row: ProbeRow
    let path: ProbePath

    var number: Int {
        (row.paths.firstIndex(of: path) ?? 0) + 1
    }

    var startTitle: String {
        "Start Part \(number)"
    }

    var instruction: String {
        [row.before, "Click \(startTitle).", row.leavesTheWindow ? "Wait until the large text changes." : nil, row.task]
            .compactMap(\.self).joined(separator: " ")
    }

    var readyStep: String {
        "Row \(row.rawValue), part \(number) of \(row.paths.count) gets ready. Touch nothing until this text changes."
    }

    var step: String {
        "Row \(row.rawValue), part \(number) of \(row.paths.count) runs now. \(row.task) "
            + "With no sound after 60 seconds, read the reason next to the start button."
    }

    var question: String {
        row == .globeKey
            ? "What did macOS do in part \(number)?"
            : "How many dots did you count in part \(number)? Write 0 for no dot."
    }
}

struct ProbeArguments {
    let report: URL?
    let gamepad: ProbeDeviceKind?

    init(_ words: [String]) {
        report = Self.value(of: "--report", in: words).map { URL(filePath: $0) }
        let numbers = Self.value(of: "--gamepad-id", in: words)?.split(separator: ":")
            .compactMap { $0.hasPrefix("0x") ? UInt32($0.dropFirst(2), radix: 16) : nil }
        gamepad = if let numbers, numbers.count == 2 {
            .gamepad(vendorID: numbers[0], productID: numbers[1])
        } else {
            nil
        }
    }

    var gamepadWords: String {
        guard case let .gamepad(vendorID, productID) = gamepad else { return "Row 12 has no device ID" }
        return String(format: "Row 12 uses the device ID 0x%04x:0x%04x", vendorID, productID)
    }

    static func value(of flag: String, in words: [String]) -> String? {
        guard let index = words.firstIndex(of: flag), words.indices.contains(index + 1) else { return nil }
        return words[index + 1]
    }
}
