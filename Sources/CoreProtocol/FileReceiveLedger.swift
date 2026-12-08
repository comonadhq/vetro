import Foundation

public enum FileWriteAuthority: Equatable, Sendable {
    case blocked
    case interactive(sessionID: UUID)
}

public enum FileReceiveStep: Equatable, Sendable {
    case openStaging(FileOffer, grant: FileTransferStatus)
    case append(FileChunk, grant: FileTransferStatus?)
    case verifyAndCommit(FileOffer)
    case abort(FileTransferID, FileTransferFailure)
    case ignore
}

public struct FileReceiveLedger: Equatable, Sendable {
    public static let creditWindowBytes: UInt64 = 128 * 1024

    private enum Phase: Equatable {
        case idle
        case receiving(sessionID: UUID, offer: FileOffer, nextOffset: UInt64, creditLimit: UInt64)
        case verifying(sessionID: UUID, offer: FileOffer)
    }

    private var phase: Phase = .idle

    public init() {}

    public var activeTransferID: FileTransferID? {
        switch phase {
        case .idle:
            nil
        case let .receiving(_, offer, _, _), let .verifying(_, offer):
            offer.transferID
        }
    }

    public var activeSessionID: UUID? {
        switch phase {
        case .idle:
            nil
        case let .receiving(sessionID, _, _, _), let .verifying(sessionID, _):
            sessionID
        }
    }

    public mutating func apply(_ frame: BulkFrame, authority: FileWriteAuthority) -> FileReceiveStep {
        guard case let .interactive(sessionID) = authority else {
            return abortActive(frameTransferID(frame), .viewOnly)
        }
        if let activeSession = activeSessionID, activeSession != sessionID {
            return abortActive(frameTransferID(frame), .disconnected)
        }
        switch (phase, frame) {
        case let (.idle, .offer(offer)):
            let limit = min(offer.size.value, Self.creditWindowBytes)
            phase = .receiving(sessionID: sessionID, offer: offer, nextOffset: 0, creditLimit: limit)
            return .openStaging(offer, grant: .credit(offer.transferID, creditLimit: limit))
        case let (.receiving(_, offer, next, limit), .chunk(chunk)) where chunk.transferID == offer.transferID:
            return appendChunk(chunk, sessionID: sessionID, offer: offer, next: next, limit: limit)
        case let (.receiving(_, offer, next, _), .complete(id)) where id == offer.transferID:
            guard next == offer.size.value else {
                return abortActive(id, .integrity)
            }
            phase = .verifying(sessionID: sessionID, offer: offer)
            return .verifyAndCommit(offer)
        case let (_, .cancel(id, _)) where id == activeTransferID:
            phase = .idle
            return .abort(id, .cancelledByClient)
        case let (.idle, .cancel(id, _)):
            return .abort(id, .cancelledByClient)
        case let (.receiving, .offer(offer)), let (.verifying, .offer(offer)):
            return .abort(offer.transferID, .busy)
        default:
            return abortActive(frameTransferID(frame), .protocolViolation)
        }
    }

    public mutating func finishCommit(_ id: FileTransferID) {
        if case let .verifying(_, offer) = phase, offer.transferID == id {
            phase = .idle
        }
    }

    public mutating func revoke(_ failure: FileTransferFailure) -> FileReceiveStep {
        abortActive(nil, failure)
    }

    private mutating func appendChunk(
        _ chunk: FileChunk,
        sessionID: UUID,
        offer: FileOffer,
        next: UInt64,
        limit: UInt64
    ) -> FileReceiveStep {
        guard chunk.offset == next, chunk.endOffset <= limit, chunk.endOffset <= offer.size.value else {
            return abortActive(offer.transferID, .protocolViolation)
        }
        let remainingCredit = limit - chunk.endOffset
        let nextLimit = remainingCredit <= Self.creditWindowBytes / 2
            ? min(offer.size.value, chunk.endOffset + Self.creditWindowBytes)
            : limit
        phase = .receiving(sessionID: sessionID, offer: offer, nextOffset: chunk.endOffset, creditLimit: nextLimit)
        let grant: FileTransferStatus? = nextLimit > limit
            ? .credit(offer.transferID, creditLimit: nextLimit)
            : nil
        return .append(chunk, grant: grant)
    }

    private mutating func abortActive(_ fallback: FileTransferID?, _ failure: FileTransferFailure) -> FileReceiveStep {
        let target = activeTransferID ?? fallback
        phase = .idle
        guard let target else {
            return .ignore
        }
        return .abort(target, failure)
    }

    private func frameTransferID(_ frame: BulkFrame) -> FileTransferID {
        switch frame {
        case let .offer(offer):
            offer.transferID
        case let .chunk(chunk):
            chunk.transferID
        case let .complete(id), let .cancel(id, _):
            id
        }
    }
}
