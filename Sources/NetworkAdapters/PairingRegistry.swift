import CryptoKit
import CryptoNoise
import Foundation
import Synchronization

public enum PairingChannelMode: Equatable, Sendable {
    case qrCode
    case manualDetails

    public var requiresManualSASConfirmation: Bool {
        switch self {
        case .qrCode:
            false
        case .manualDetails:
            true
        }
    }
}

public struct PairingTicket: Equatable, Sendable {
    public static let ticketIDByteCount = 16
    public static let defaultTTLSeconds: Int64 = 120

    public let offerID: UUID
    public let ticketID: Data
    public let preSharedKey: NoisePreSharedKey
    public let expiresAtUnixSeconds: Int64
    public let mode: PairingChannelMode

    public init(
        offerID: UUID = UUID(),
        preSharedKey: NoisePreSharedKey,
        expiresAtUnixSeconds: Int64,
        mode: PairingChannelMode
    ) {
        self.offerID = offerID
        ticketID = Self.deriveTicketID(from: preSharedKey)
        self.preSharedKey = preSharedKey
        self.expiresAtUnixSeconds = expiresAtUnixSeconds
        self.mode = mode
    }

    public static func deriveTicketID(from preSharedKey: NoisePreSharedKey) -> Data {
        var material = Data("vetro-ticket-id-v1".utf8)
        material.append(preSharedKey.rawBytes)
        return Data(SHA256.hash(data: material).prefix(ticketIDByteCount))
    }

    public func makePayload(
        hostPublicKey: NoisePublicKey,
        endpoints: [String],
        hostName: String
    ) throws(NoiseError) -> PairingPayload {
        try PairingPayload(
            hostPublicKey: hostPublicKey,
            preSharedKey: preSharedKey,
            expiresAtUnixSeconds: expiresAtUnixSeconds,
            endpoints: endpoints,
            hostName: hostName
        )
    }
}

struct PairingTicketOwnerGeneration: Equatable, Sendable {
    let ownerID: UUID
    let generation: UInt64
}

public struct PairingRegistryState: Equatable, Sendable {
    enum TicketRecord: Equatable, Sendable {
        case active(PairingTicket)
        case consumed
    }

    var records: [Data: TicketRecord] = [:]
    var latestOwnerGenerations: [UUID: UInt64] = [:]
    var activeOfferID: UUID?

    public init() {}

    public func issuing(_ ticket: PairingTicket) -> Self {
        var next = invalidatingActiveTickets()
        next.records[ticket.ticketID] = .active(ticket)
        next.activeOfferID = ticket.offerID
        return next
    }

    func issuing(_ ticket: PairingTicket, owner: PairingTicketOwnerGeneration) -> Self {
        guard owner.generation >= (latestOwnerGenerations[owner.ownerID] ?? 0) else {
            return self
        }
        var next = invalidatingActiveTickets()
        next.latestOwnerGenerations[owner.ownerID] = owner.generation
        next.records[ticket.ticketID] = .active(ticket)
        next.activeOfferID = ticket.offerID
        return next
    }

    public func invalidatingActiveTickets() -> Self {
        var next = self
        next.records = next.records.filter { _, record in
            switch record {
            case .consumed:
                true
            case .active:
                false
            }
        }
        next.activeOfferID = nil
        return next
    }

    func invalidatingActiveTickets(owner: PairingTicketOwnerGeneration) -> Self {
        guard owner.generation >= (latestOwnerGenerations[owner.ownerID] ?? 0) else {
            return self
        }
        var next = invalidatingActiveTickets()
        next.latestOwnerGenerations[owner.ownerID] = owner.generation
        return next
    }

    func invalidatingActiveTicket(matchingOfferID offerID: UUID) -> Self {
        var next = self
        next.records = next.records.filter { _, record in
            switch record {
            case .consumed:
                true
            case let .active(ticket):
                ticket.offerID != offerID
            }
        }
        if next.activeOfferID == offerID {
            next.activeOfferID = nil
        }
        return next
    }

    func retiringOffer(offerID: UUID) -> Self {
        invalidatingActiveTicket(matchingOfferID: offerID)
    }

    public func purgingExpired(nowUnixSeconds: Int64) -> Self {
        var next = self
        for (ticketID, record) in next.records {
            if case let .active(ticket) = record, nowUnixSeconds >= ticket.expiresAtUnixSeconds {
                next.records.removeValue(forKey: ticketID)
                if next.activeOfferID == ticket.offerID {
                    next.activeOfferID = nil
                }
            }
        }
        return next
    }

    public func consuming(
        ticketID: Data,
        nowUnixSeconds: Int64
    ) -> (result: Result<PairingTicket, NetworkAdapterError>, next: Self) {
        guard ticketID.count == PairingTicket.ticketIDByteCount else {
            return (.failure(.invalidHandshakeHeader), self)
        }
        guard let existing = records[ticketID] else {
            return (.failure(.pairingNotActive), self)
        }
        switch existing {
        case .consumed:
            return (.failure(.pairingTokenReplayed), self)
        case let .active(ticket):
            var next = self
            next.records[ticketID] = .consumed
            guard nowUnixSeconds < ticket.expiresAtUnixSeconds else {
                if next.activeOfferID == ticket.offerID {
                    next.activeOfferID = nil
                }
                return (.failure(.pairingTokenExpired), next)
            }
            return (.success(ticket), next)
        }
    }

    public func isOfferCurrent(_ offerID: UUID) -> Bool {
        activeOfferID == offerID
    }
}

public actor PairingRegistry {
    private let state = Mutex(PairingRegistryState())

    public init() {}

    public func issueTicket(
        mode: PairingChannelMode,
        nowUnixSeconds: Int64,
        ttlSeconds: Int64 = PairingTicket.defaultTTLSeconds,
        preSharedKey: NoisePreSharedKey = .generate()
    ) -> PairingTicket {
        let clampedTTL = max(1, min(ttlSeconds, PairingTicket.defaultTTLSeconds))
        let ticket = PairingTicket(
            preSharedKey: preSharedKey,
            expiresAtUnixSeconds: nowUnixSeconds + clampedTTL,
            mode: mode
        )
        state.withLock { current in
            current = current.issuing(ticket)
        }
        return ticket
    }

    func issueTicket(
        mode: PairingChannelMode,
        nowUnixSeconds: Int64,
        ttlSeconds: Int64 = PairingTicket.defaultTTLSeconds,
        preSharedKey: NoisePreSharedKey = .generate(),
        owner: PairingTicketOwnerGeneration
    ) -> PairingTicket {
        let clampedTTL = max(1, min(ttlSeconds, PairingTicket.defaultTTLSeconds))
        let ticket = PairingTicket(
            preSharedKey: preSharedKey,
            expiresAtUnixSeconds: nowUnixSeconds + clampedTTL,
            mode: mode
        )
        state.withLock { current in
            current = current.issuing(ticket, owner: owner)
        }
        return ticket
    }

    public func invalidateActiveTickets() {
        invalidateActiveTicketsImmediately()
    }

    func invalidateActiveTickets(owner: PairingTicketOwnerGeneration) {
        state.withLock { current in
            current = current.invalidatingActiveTickets(owner: owner)
        }
    }

    func invalidateActiveTicket(matchingOfferID offerID: UUID) {
        state.withLock { current in
            current = current.invalidatingActiveTicket(matchingOfferID: offerID)
        }
    }

    nonisolated func isOfferCurrent(_ offerID: UUID) -> Bool {
        state.withLock { $0.isOfferCurrent(offerID) }
    }

    nonisolated func retireOffer(offerID: UUID) {
        state.withLock { current in
            current = current.retiringOffer(offerID: offerID)
        }
    }

    public func consume(ticketID: Data, nowUnixSeconds: Int64) throws(NetworkAdapterError) -> PairingTicket {
        let result = state.withLock { current -> Result<PairingTicket, NetworkAdapterError> in
            let transition = current.consuming(ticketID: ticketID, nowUnixSeconds: nowUnixSeconds)
            current = transition.next
            return transition.result
        }
        return try result.get()
    }

    public func purgeExpired(nowUnixSeconds: Int64) {
        state.withLock { current in
            current = current.purgingExpired(nowUnixSeconds: nowUnixSeconds)
        }
    }
}

public extension PairingRegistry {
    nonisolated func invalidateActiveTicketsImmediately() {
        state.withLock { current in
            current = current.invalidatingActiveTickets()
        }
    }
}
