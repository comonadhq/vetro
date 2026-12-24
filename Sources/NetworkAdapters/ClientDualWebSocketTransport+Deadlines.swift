import CryptoNoise
import Foundation

extension ClientDualWebSocketTransport {
    enum ConnectMode {
        case pairing(
            ticketID: Data,
            preSharedKey: NoisePreSharedKey,
            clientName: String,
            approval: (wait: PairingApprovalWait, showCode: ClientQuicTransport.ProvisionalSASObserver)?
        )
        case reconnect

        var approvalWait: PairingApprovalWait? {
            guard case let .pairing(_, _, _, approval) = self else {
                return nil
            }
            return approval?.wait
        }
    }

    struct ConnectDeadlines {
        let handshake: ContinuousClock.Instant
        let overall: ContinuousClock.Instant
        let sessionTimeout: TimeInterval

        init(timeoutSeconds: TimeInterval) {
            let clamped = max(0.05, timeoutSeconds)
            let overallDeadline = deadlineFromNow(seconds: clamped)
            let drainReserveSeconds = min(0.15, clamped * 0.25)
            overall = overallDeadline
            handshake = overallDeadline - .nanoseconds(Int64((drainReserveSeconds * 1_000_000_000.0).rounded()))
            sessionTimeout = max(clamped + 0.5, 1.0)
        }
    }
}
