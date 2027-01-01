import CoreProtocol
import CryptoNoise
import Foundation
import Network
import TransportCore

public enum WordLineAnswer: Sendable {
    public enum Refusal: Equatable, Sendable {
        case noAnswer
        case noLocalWay
        case busy
        case removedFromHost
        case hostTooOld
        case otherVersion(UInt16)
    }

    case open(WordLine<PhoneWords, MacEar>)
    case refused(Refusal)
}

/// Finds a paired Mac on the local network or in Tailscale and opens a Word Line. It never uses a tunnel.
public struct WordLineClient: Sendable {
    typealias Dialer = ShortRequestDialer<WordLine<PhoneWords, MacEar>>

    private let dialer: Dialer
    private let olderMacs: ShortRequestDialer<Void>?

    public init(
        clientStaticKey: NoisePrivateKey,
        hostAddressResolver: @escaping ConnectionCheckEngine.HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver,
        nearbyMacs: NearbyMacUpdates? = nil
    ) {
        let ways = Ways(
            clientStaticKey: clientStaticKey,
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: tailnetDialEndpoint,
            nearbyMacs: nearbyMacs
        )
        self.init(
            dialer: ways.dialer { phone, endpoint, attempt throws(NetworkAdapterError) in
                try await phone.openWordLine(
                    endpoint: endpoint,
                    hostPublicKey: attempt.hostPublicKey,
                    timeoutSeconds: attempt.timeoutSeconds
                )
            },
            olderMacs: ways.dialer { phone, endpoint, attempt throws(NetworkAdapterError) in
                try await phone.checkOlderHostQuickPowerSupport(
                    endpoint: endpoint,
                    hostPublicKey: attempt.hostPublicKey,
                    deadline: deadlineFromNow(seconds: attempt.timeoutSeconds)
                )
            }
        )
    }

    init(dialer: Dialer, olderMacs: ShortRequestDialer<Void>? = nil) {
        (self.dialer, self.olderMacs) = (dialer, olderMacs)
    }

    public func open(
        routes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 6
    ) async -> WordLineAnswer {
        let direct = routes.filter { !$0.isTunnel }
        let attempt = ShortRequestAttempt(
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds,
            canSendFrame: { !Task.isCancelled }
        )
        for address in await dialer.search(direct, for: attempt).addresses {
            let deadline = deadlineFromNow(seconds: timeoutSeconds)
            switch await dialer.send(attempt, to: address) {
            case let .success((line, _)):
                guard !Task.isCancelled else {
                    await line.close()
                    return .refused(.noAnswer)
                }
                return .open(line)
            case let .failure(failure):
                let left = attempt.limited(to: (deadline - .now) / .seconds(1))
                if let refusal = await refusal(for: failure, at: address, asking: left) {
                    return .refused(refusal)
                }
            }
        }
        return .refused(direct.count < routes.count ? .noLocalWay : .noAnswer)
    }

    private func refusal(
        for failure: ShortRequestFailure,
        at address: ShortRequestAddress,
        asking attempt: ShortRequestAttempt
    ) async -> WordLineAnswer.Refusal? {
        guard failure == .network(.noise(.authenticationFailed)), attempt.timeoutSeconds > 0,
              case let .failure(reason) = await olderMacs?.send(attempt, to: address)
        else {
            return WordLineAnswer.Refusal(decided: failure)
        }
        return WordLineAnswer.Refusal(decided: reason)
    }
}

private struct Ways {
    typealias Sender<Reply> = @Sendable (
        ClientQuicTransport,
        NWEndpoint,
        ShortRequestAttempt
    ) async throws(NetworkAdapterError) -> Reply

    let clientStaticKey: NoisePrivateKey
    let hostAddressResolver: ConnectionCheckEngine.HostAddressResolver
    let tailnetDialEndpoint: TailnetDialEndpointResolver
    let nearbyMacs: NearbyMacUpdates?

    func dialer<Reply: Sendable>(_ send: @escaping Sender<Reply>) -> ShortRequestDialer<Reply> {
        ShortRequestDialer(
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: tailnetDialEndpoint,
            cloudflareAuthProvider: { _ in .none },
            addressCheck: ConnectionCheckEngine(
                clientStaticKey: clientStaticKey,
                hostAddressResolver: hostAddressResolver,
                tailnetDialEndpoint: tailnetDialEndpoint,
                cloudflareAuthProvider: { _ in .none }
            ),
            nearbyMacs: nearbyMacs.map { updates in
                NearbyMacs(
                    updates: updates,
                    ask: NearbyMacs<Reply>.question(clientStaticKey: clientStaticKey),
                    send: { [clientStaticKey] attempt, mac throws(NetworkAdapterError) in
                        try await send(ClientQuicTransport(clientStaticKey: clientStaticKey), mac.endpoint, attempt)
                    }
                )
            },
            sendQUIC: { [clientStaticKey] attempt, host, port throws(NetworkAdapterError) in
                let phone = ClientQuicTransport(clientStaticKey: clientStaticKey)
                return try await send(phone, phone.quicEndpoint(host: host, port: port), attempt)
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in
                throw .connectionClosed
            }
        )
    }
}

private extension WordLineAnswer.Refusal {
    init?(decided failure: ShortRequestFailure) {
        switch failure {
        case .network(.hostBusy): self = .busy
        case .network(.unauthorizedPeer): self = .removedFromHost
        case .network(.hostDoesNotSupportQuickPower): self = .hostTooOld
        case let .network(.protocolViolation(.unsupportedProtocolVersion(version))): self = .otherVersion(version)
        case .cancelled, .timedOut, .noTailnetEndpoint, .unresolvedHost, .network: return nil
        }
    }
}

private extension TransportRoute {
    var isTunnel: Bool {
        switch self {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel: true
        case .localNetwork, .tailnet: false
        }
    }
}
