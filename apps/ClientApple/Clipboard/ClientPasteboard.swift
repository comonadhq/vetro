import CoreProtocol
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
    case macIsLocked
    case empty
    case tooLarge
    case imageTooLarge(URL)
    case imageRefused
    case macTooOld
    case busy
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
        case .macIsLocked:
            "The Mac is locked. Unlock it, then send this again."
        case .empty:
            "There is nothing here that the Mac can paste. Copy a text or an image, then try again."
        case .tooLarge:
            "The copied text is too long. Copy a shorter part, then try again."
        case .imageTooLarge:
            "The clipboard takes images up to 16 MB and 50 megapixels. Send this image as a file."
        case .imageRefused:
            "The Mac could not take the image. Copy it again, then try again."
        case .macTooOld:
            "Vetro on the Mac is too old for images. Update Vetro on the Mac."
        case .busy:
            "Another transfer is on its way. Wait for it, then try again."
        case .duplicate:
            "The Mac already has this text."
        }
    }
}

extension ClipboardImageType {
    static let phoneOrder: [Self] = [.png, .heic, .jpeg]

    var identifier: String {
        switch self {
        case .png: "public.png"
        case .jpeg: "public.jpeg"
        case .heic: "public.heic"
        }
    }
}

extension ClipboardNotice {
    var message: LocalizedStringResource {
        switch self {
        case .textTooLarge: "The text on the Mac clipboard is larger than 32 KB. Copy a shorter part on the Mac."
        case .imageTooLarge:
            "The image on the Mac clipboard is over 16 MB or 50 megapixels. Copy a smaller image on the Mac."
        case .accessDenied:
            """
            macOS does not let Vetro read the clipboard. \
            Allow Vetro in System Settings on the Mac, in Paste from Other Apps.
            """
        }
    }
}

@MainActor
protocol ClientPasteboardAccessing: AnyObject {
    var imageType: ClipboardImageType? { get }
    var changeCount: Int { get }
    func copyImage(_ type: ClipboardImageType, into folder: URL) async throws -> URL
    func readString() -> String?
    func writeString(_ text: String)
    func writeImage(_ data: Data, type: ClipboardImageType)
}

@MainActor
final class SystemClientPasteboard: ClientPasteboardAccessing {
    private var imageProvider: NSItemProvider? {
        UIPasteboard.general.itemProviders.first { provider in
            ClipboardImageType.phoneOrder.contains { provider.hasItemConformingToTypeIdentifier($0.identifier) }
        }
    }

    var imageType: ClipboardImageType? {
        guard UIPasteboard.general.hasImages, let provider = imageProvider else {
            return nil
        }
        return ClipboardImageType.phoneOrder.first { provider.registeredTypeIdentifiers.contains($0.identifier) }
    }

    var changeCount: Int {
        UIPasteboard.general.changeCount
    }

    func copyImage(_ type: ClipboardImageType, into folder: URL) async throws -> URL {
        guard let imageProvider else {
            throw CocoaError(.fileReadUnknown)
        }
        return try await imageProvider.copyFile(ofType: type.identifier, into: folder)
    }

    func readString() -> String? {
        UIPasteboard.general.string
    }

    func writeString(_ text: String) {
        UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: text]], options: [.localOnly: true])
    }

    func writeImage(_ data: Data, type: ClipboardImageType) {
        UIPasteboard.general.setItems([[type.identifier: data]], options: [.localOnly: true])
    }
}
