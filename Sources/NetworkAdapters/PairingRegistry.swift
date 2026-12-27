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
    public let deadline: ContinuousClock.Instant
    public let mode: PairingChannelMode

    public init(
        offerID: UUID = UUID(),
        preSharedKey: NoisePreSharedKey,
        expiresAtUnixSeconds: Int64,
        deadline: ContinuousClock.Instant = .now + .seconds(defaultTTLSeconds),
        mode: PairingChannelMode
    ) {
        self.offerID = offerID
        ticketID = Self.deriveTicketID(from: preSharedKey)
        self.preSharedKey = preSharedKey
        self.expiresAtUnixSeconds = expiresAtUnixSeconds
        self.deadline = deadline
        self.mode = mode
    }

    public func secondsLeft(
        nowUnixSeconds: Int64,
        monotonicNow: ContinuousClock.Instant = .now
    ) -> Int64 {
        let untilDeadline = monotonicNow.duration(to: deadline).components
        let startedSeconds = untilDeadline.seconds + (untilDeadline.attoseconds > 0 ? 1 : 0)
        return max(0, min(expiresAtUnixSeconds - nowUnixSeconds, startedSeconds))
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
    var digitAnswers = 0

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
        next.digitAnswers = 0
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

    public func purgingExpired(nowUnixSeconds: Int64, monotonicNow: ContinuousClock.Instant) -> Self {
        var next = self
        for (ticketID, record) in next.records {
            if case let .active(ticket) = record,
               ticket.secondsLeft(nowUnixSeconds: nowUnixSeconds, monotonicNow: monotonicNow) == 0 {
                next.records.removeValue(forKey: ticketID)
                if next.activeOfferID == ticket.offerID {
                    next.activeOfferID = nil
                }
            }
        }
        return next
    }

    func activeTicket(
        ticketID: Data,
        nowUnixSeconds: Int64,
        monotonicNow: ContinuousClock.Instant
    ) -> Result<PairingTicket, NetworkAdapterError> {
        guard ticketID.count == PairingTicket.ticketIDByteCount else {
            return .failure(.invalidHandshakeHeader)
        }
        switch records[ticketID] {
        case .none:
            return .failure(.pairingNotActive)
        case .consumed:
            return .failure(.pairingTokenReplayed)
        case let .active(ticket):
            let isLive = ticket.secondsLeft(nowUnixSeconds: nowUnixSeconds, monotonicNow: monotonicNow) > 0
            return isLive ? .success(ticket) : .failure(.pairingTokenExpired)
        }
    }

    public func consuming(
        ticketID: Data,
        nowUnixSeconds: Int64,
        monotonicNow: ContinuousClock.Instant
    ) -> (result: Result<PairingTicket, NetworkAdapterError>, next: Self) {
        let result = activeTicket(ticketID: ticketID, nowUnixSeconds: nowUnixSeconds, monotonicNow: monotonicNow)
        guard case let .active(ticket) = records[ticketID] else {
            return (result, self)
        }
        var next = self
        next.records[ticketID] = .consumed
        if case .failure = result, next.activeOfferID == ticket.offerID {
            next.activeOfferID = nil
        }
        return (result, next)
    }

    public func isOfferCurrent(_ offerID: UUID) -> Bool {
        activeOfferID == offerID
    }

    func isWaiting(_ ticket: PairingTicket) -> Bool {
        records[ticket.ticketID] == .active(ticket)
    }
}

public actor PairingRegistry {
    private static let mostDigitAnswers = 16

    private let state = Mutex(PairingRegistryState())
    private let monotonicNow: @Sendable () -> ContinuousClock.Instant

    public init(monotonicNow: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.monotonicNow = monotonicNow
    }

    nonisolated func secondsLeft(of ticket: PairingTicket, nowUnixSeconds: Int64) -> Int64 {
        ticket.secondsLeft(nowUnixSeconds: nowUnixSeconds, monotonicNow: monotonicNow())
    }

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
            deadline: monotonicNow() + .seconds(clampedTTL),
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
            deadline: monotonicNow() + .seconds(clampedTTL),
            mode: mode
        )
        state.withLock { current in
            current = current.issuing(ticket, owner: owner)
        }
        return ticket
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
            current = current.invalidatingActiveTicket(matchingOfferID: offerID)
        }
    }

    nonisolated func takeDigitAnswer(for ticket: PairingTicket) -> Bool {
        state.withLock { current in
            guard current.isWaiting(ticket), current.digitAnswers < Self.mostDigitAnswers else {
                return false
            }
            current.digitAnswers += 1
            return true
        }
    }

    nonisolated func endAfterLastDigitAnswer(_ ticket: PairingTicket) -> Bool {
        state.withLock { current in
            guard current.isWaiting(ticket), current.digitAnswers == Self.mostDigitAnswers else {
                return false
            }
            current = current.invalidatingActiveTickets()
            return true
        }
    }

    nonisolated func activeTicket(
        ticketID: Data,
        nowUnixSeconds: Int64
    ) throws(NetworkAdapterError) -> PairingTicket {
        try state.withLock {
            $0.activeTicket(ticketID: ticketID, nowUnixSeconds: nowUnixSeconds, monotonicNow: monotonicNow())
        }.get()
    }

    public func consume(ticketID: Data, nowUnixSeconds: Int64) throws(NetworkAdapterError) -> PairingTicket {
        let result = state.withLock { current -> Result<PairingTicket, NetworkAdapterError> in
            let transition = current.consuming(
                ticketID: ticketID,
                nowUnixSeconds: nowUnixSeconds,
                monotonicNow: monotonicNow()
            )
            current = transition.next
            return transition.result
        }
        return try result.get()
    }

    public func purgeExpired(nowUnixSeconds: Int64) {
        state.withLock { current in
            current = current.purgingExpired(nowUnixSeconds: nowUnixSeconds, monotonicNow: monotonicNow())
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
