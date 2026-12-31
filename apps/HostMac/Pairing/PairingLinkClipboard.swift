import AppKit
import Foundation

@MainActor
final class PairingLinkClipboard {
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private let pasteboard: NSPasteboard
    private var ownChange: Int?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func copy(_ link: String) {
        let item = NSPasteboardItem()
        item.setString(link, forType: .string)
        item.setData(Data(), forType: Self.concealedType)
        pasteboard.clearContents()
        ownChange = pasteboard.writeObjects([item]) ? pasteboard.changeCount : nil
    }

    func clear() {
        if let ownChange, ownChange == pasteboard.changeCount {
            pasteboard.clearContents()
        }
        ownChange = nil
    }
}

extension HostSessionController {
    var manualPairingLink: String? {
        guard let offer = activePairingOffer, offer.mode == .manualDetails, !offer.isUsed else {
            return nil
        }
        return offer.qrURI
    }

    func copyPairingLink() {
        if let manualPairingLink {
            pairingLinkClipboard.copy(manualPairingLink)
        }
    }

    func clearOldPairingLink(after offer: ActivePairingOffer?) {
        let isSameTicket = offer?.ticket.ticketID == activePairingOffer?.ticket.ticketID
        if !isSameTicket || activePairingOffer?.isUsed == true {
            pairingLinkClipboard.clear()
        }
    }
}
