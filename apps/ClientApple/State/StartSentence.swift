import Foundation

struct StartSentence {
    let setup: StartSetup

    func opening(_ open: StartOpen, macName: String?) -> LocalizedStringResource? {
        switch (open, macName, way) {
        case (.lastUsed, _, nil): nil
        case let (.lastUsed, _, way?): "If you left a Mac open, Vetro opens it \(way)."
        case let (.mac, name?, nil): "Vetro opens \(name)."
        case let (.mac, name?, way?): "Vetro opens \(name) \(way)."
        case (.list, _, nil), (.mac, nil, nil): "Vetro shows your Macs first."
        case let (.list, _, way?), let (.mac, nil, way?): "Vetro shows your Macs first. A Mac opens \(way)."
        }
    }

    func of(_ macName: String) -> LocalizedStringResource? {
        way.map { "\(macName) opens \($0)." }
    }

    private var way: String? {
        switch (setup.view, setup.finger) {
        case (.lastUsed, .lastUsed): nil
        case (.lastUsed, .pointer): String(localized: "with Pointer")
        case (.lastUsed, .touch): String(localized: "with Touch")
        case (.split, .lastUsed): String(localized: "in Split View")
        case (.split, .pointer): String(localized: "in Split View with Pointer")
        case (.split, .touch): String(localized: "in Split View with Touch")
        case (.full, .lastUsed): String(localized: "with the full picture")
        case (.full, .pointer): String(localized: "with the full picture and Pointer")
        case (.full, .touch): String(localized: "with the full picture and Touch")
        }
    }
}
