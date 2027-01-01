import CoreProtocol
import CryptoNoise
import Foundation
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

    public init(
        clientStaticKey: NoisePrivateKey,
        hostAddressResolver: @escaping ConnectionCheckEngine.HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver,
        nearbyMacs: NearbyMacUpdates? = nil
    ) {
        self.init(dialer: Dialer(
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
                    ask: NearbyMacs<WordLine<PhoneWords, MacEar>>.question(clientStaticKey: clientStaticKey),
                    send: { attempt, mac throws(NetworkAdapterError) in
                        try await ClientQuicTransport(clientStaticKey: clientStaticKey).openWordLine(
                            endpoint: mac.endpoint,
                            hostPublicKey: attempt.hostPublicKey,
                            timeoutSeconds: attempt.timeoutSeconds
                        )
                    }
                )
            },
            sendQUIC: { attempt, host, port throws(NetworkAdapterError) in
                let phone = ClientQuicTransport(clientStaticKey: clientStaticKey)
                return try await phone.openWordLine(
                    endpoint: phone.quicEndpoint(host: host, port: port),
                    hostPublicKey: attempt.hostPublicKey,
                    timeoutSeconds: attempt.timeoutSeconds
                )
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in
                throw .connectionClosed
            }
        ))
    }

    init(dialer: Dialer) {
        self.dialer = dialer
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
            switch await dialer.send(attempt, to: address) {
            case let .success((line, _)):
                guard !Task.isCancelled else {
                    await line.close()
                    return .refused(.noAnswer)
                }
                return .open(line)
            case let .failure(failure):
                if let refusal = WordLineAnswer.Refusal(decided: failure) {
                    return .refused(refusal)
                }
            }
        }
        return .refused(direct.count < routes.count ? .noLocalWay : .noAnswer)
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
