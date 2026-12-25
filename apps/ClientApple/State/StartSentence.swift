import Foundation

struct StartSentence {
    let setup: StartSetup
    let isPad: Bool

    func opening(_ open: StartOpen, macName: String?) -> LocalizedStringResource {
        switch (open, macName) {
        case (.lastUsed, _):
            "If you left a Mac open, Vetro opens it \(view), and your finger \(finger)."
        case let (.mac, name?):
            "Vetro opens \(name) \(view), and your finger \(finger)."
        case (.list, _), (.mac, nil):
            "Vetro shows your Macs first, a Mac opens \(view), and your finger \(finger)."
        }
    }

    func of(_ macName: String) -> LocalizedStringResource {
        "\(macName) opens \(view), and your finger \(finger)."
    }

    private var view: String {
        switch setup.view {
        case .lastUsed where isPad:
            String(localized: "in the last view (full picture with a hardware keyboard or a mouse)")
        case .lastUsed:
            String(localized: "in the last view (full picture with a hardware keyboard or in landscape)")
        case .full: String(localized: "with the full picture")
        case .split where isPad: String(localized: "in Split View (full picture with a hardware keyboard or a mouse)")
        case .split: String(localized: "in Split View (full picture with a hardware keyboard or in landscape)")
        }
    }

    private var finger: String {
        switch setup.finger {
        case .lastUsed: String(localized: "works as it did last time")
        case .pointer: String(localized: "moves the pointer")
        case .touch: String(localized: "touches the Mac screen")
        }
    }
}
