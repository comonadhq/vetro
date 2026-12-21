import CryptoKit
import CryptoNoise
import Foundation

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

struct PairingTicketOwnerGeneration: Sendable {
    let ownerID: UUID
    let generation: UInt64
}

public actor PairingRegistry {
    private enum TicketRecord {
        case active(PairingTicket)
        case consumed
    }

    private var records: [Data: TicketRecord] = [:]
    private var latestOwnerGenerations: [UUID: UInt64] = [:]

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
        removeAllActiveTickets()
        records[ticket.ticketID] = .active(ticket)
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
        guard owner.generation >= (latestOwnerGenerations[owner.ownerID] ?? 0) else {
            return ticket
        }
        latestOwnerGenerations[owner.ownerID] = owner.generation
        removeAllActiveTickets()
        records[ticket.ticketID] = .active(ticket)
        return ticket
    }

    public func invalidateActiveTickets() {
        removeAllActiveTickets()
    }

    func invalidateActiveTickets(owner: PairingTicketOwnerGeneration) {
        guard owner.generation >= (latestOwnerGenerations[owner.ownerID] ?? 0) else {
            return
        }
        latestOwnerGenerations[owner.ownerID] = owner.generation
        removeAllActiveTickets()
    }

    func invalidateActiveTicket(matchingOfferID offerID: UUID) {
        records = records.filter { _, record in
            switch record {
            case .consumed:
                true
            case let .active(ticket):
                ticket.offerID != offerID
            }
        }
    }

    public func consume(ticketID: Data, nowUnixSeconds: Int64) throws(NetworkAdapterError) -> PairingTicket {
        guard ticketID.count == PairingTicket.ticketIDByteCount else {
            throw .invalidHandshakeHeader
        }
        guard let existing = records[ticketID] else {
            throw .pairingNotActive
        }
        switch existing {
        case .consumed:
            throw .pairingTokenReplayed
        case let .active(ticket):
            records[ticketID] = .consumed
            guard nowUnixSeconds < ticket.expiresAtUnixSeconds else {
                throw .pairingTokenExpired
            }
            return ticket
        }
    }

    public func purgeExpired(nowUnixSeconds: Int64) {
        records = records.filter { _, record in
            switch record {
            case .consumed:
                true
            case let .active(ticket):
                nowUnixSeconds < ticket.expiresAtUnixSeconds
            }
        }
    }

    private func removeAllActiveTickets() {
        records = records.filter { _, record in
            switch record {
            case .consumed:
                true
            case .active:
                false
            }
        }
    }
}
