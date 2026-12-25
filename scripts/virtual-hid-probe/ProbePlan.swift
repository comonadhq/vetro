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
            "Choose another keyboard layout in the menu bar. Choose the first layout again after part 2."
        case .darkDisplay:
            "First set the password delay of the Lock Screen to 5 minutes or more. Set a hot corner for a dark display."
        case .ownGamepad, .permittedGamepad:
            "Disconnect each other gamepad."
        default:
            nil
        }
    }

    var task: String {
        switch self {
        case .textField, .secureField, .secondLayout, .gameInput, .stoppedProcess, .ownGamepad, .permittedGamepad:
            "Do not touch the keyboard or the mouse for 15 seconds."
        case .lockScreen:
            "Lock the Mac within 60 seconds. Wait 15 seconds and count the dots. "
                + "Delete the dots before you type your password. Then write the number in this window."
        case .systemPrompt:
            "Open a system password prompt within 15 seconds and click in its field. "
                + "Wait 10 seconds, count the dots and cancel the prompt. Then write the number in this window."
        case .passwordManager:
            "Open the locked window of the password manager within 15 seconds and click in its field. "
                + "Wait 10 seconds, count the dots and delete them. Then write the number in this window."
        case .globeKey:
            "Look at what macOS does. Then write it in this window."
        case .darkDisplay:
            "Turn the display off within 60 seconds with the hot corner. "
                + "The probe window must stay in front. Turn the display on after 30 seconds. "
                + "Delete each dot before you type a password."
        }
    }

    var parts: [ProbePart] {
        paths.map { ProbePart(row: self, path: $0) }
    }

    var paths: [ProbePath] {
        switch self {
        case .ownGamepad, .permittedGamepad: [.virtual]
        default: ProbePath.allCases
        }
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
        [row.before, "Click \(startTitle).", row.task].compactMap(\.self).joined(separator: " ")
    }

    var step: String {
        "Row \(row.rawValue), part \(number) of \(row.paths.count) runs now. \(row.task)"
    }

    var question: String {
        row == .globeKey ? "What did macOS do in part \(number)?" : "How many dots did you count in part \(number)?"
    }
}

struct ProbeArguments {
    let report: URL?
    let gamepad: ProbeDeviceKind?

    init(_ words: [String]) {
        report = Self.value(of: "--report", in: words).map { URL(filePath: $0) }
        let numbers = Self.value(of: "--gamepad-id", in: words)?.split(separator: ":")
            .compactMap { UInt32($0, radix: 16) }
        gamepad = if let numbers, numbers.count == 2 {
            .gamepad(vendorID: numbers[0], productID: numbers[1])
        } else {
            nil
        }
    }

    static func value(of flag: String, in words: [String]) -> String? {
        guard let index = words.firstIndex(of: flag), words.indices.contains(index + 1) else { return nil }
        return words[index + 1]
    }
}
