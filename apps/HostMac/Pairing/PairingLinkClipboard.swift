import AppKit
import Foundation

@MainActor
final class PairingLinkClipboard {
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private let pasteboard: NSPasteboard
    private let keeper: HostKeeperCall?
    private var ownCopy: HostOwnCopy?

    init(
        pasteboard: NSPasteboard = .general,
        keeper: URL? = SystemLaunchAtStartupManager.keeperBundle?.executableURL
    ) {
        self.pasteboard = pasteboard
        self.keeper = keeper.map { HostKeeperCall(executableURL: $0) }
    }

    @discardableResult
    func copy(_ link: String, forSeconds life: Int64) -> Bool {
        let item = NSPasteboardItem()
        item.setString(link, forType: .string)
        item.setData(Data(), forType: Self.concealedType)
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            ownCopy = nil
            return false
        }
        let copy = HostOwnCopy(board: pasteboard.name.rawValue, change: pasteboard.changeCount)
        ownCopy = copy
        _ = keeper?.start(.clearCopy(copy, afterSeconds: life))
        return true
    }

    func clear() {
        ownCopy?.clear()
        ownCopy = nil
    }
}

extension HostSessionController {
    var manualPairingLink: String? {
        guard let offer = activePairingOffer, offer.mode == .manualDetails, !offer.isUsed else {
            return nil
        }
        return offer.qrURI
    }

    @discardableResult
    func copyPairingLink() -> Bool {
        guard let manualPairingLink,
              let secondsLeft = activePairingOffer?.ticket.secondsLeft(nowUnixSeconds: clock()), secondsLeft > 0
        else {
            return false
        }
        return pairingLinkClipboard.copy(manualPairingLink, forSeconds: secondsLeft)
    }

    func clearOldPairingLink(after offer: ActivePairingOffer?) {
        let isSameTicket = offer?.ticket.ticketID == activePairingOffer?.ticket.ticketID
        if !isSameTicket || activePairingOffer?.isUsed == true {
            pairingLinkClipboard.clear()
        }
    }
}
