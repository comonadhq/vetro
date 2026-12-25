import Foundation
import UIKit

enum ClientClipboardPreference {
    static let storageKey = "uk.co.comonad.vetro.client.clipboardSyncEnabled"
}

enum ClientClipboardPushStatus: Equatable, Sendable {
    case idle
    case sending(requestID: UUID)
    case applied
    case blockedViewOnly
    case empty
    case tooLarge
    case duplicate

    var noticeText: LocalizedStringResource? {
        switch self {
        case .idle:
            nil
        case .sending:
            "Sending clipboard to Mac…"
        case .applied:
            "Sent clipboard to Mac."
        case .blockedViewOnly:
            ControlRefusal.text
        case .empty:
            "There is no copied text here. Copy some text, then try again."
        case .tooLarge:
            "The copied text is too long. Copy a shorter part, then try again."
        case .duplicate:
            "The Mac already has this text."
        }
    }
}

@MainActor
protocol ClientPasteboardAccessing: AnyObject {
    func readString() -> String?
    func writeString(_ text: String)
}

@MainActor
final class SystemClientPasteboard: ClientPasteboardAccessing {
    func readString() -> String? {
        UIPasteboard.general.string
    }

    func writeString(_ text: String) {
        UIPasteboard.general.string = text
    }
}
