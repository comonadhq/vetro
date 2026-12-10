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
            "Clipboard push is blocked in View-Only mode."
        case .empty:
            "Clipboard has no text to send."
        case .tooLarge:
            "Clipboard exceeds the 32 KB limit."
        case .duplicate:
            "Clipboard item was already applied."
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
