import CryptoNoise
import Foundation

public enum HandshakeWireMode: UInt8, Equatable, Sendable {
    case pairing = 0x01
    case reconnect = 0x02
    case probe = 0x03
    case powerAction = 0x04
    case status = 0x05
    case wordLine = 0x06

    var noisePattern: NoisePattern {
        self == .pairing ? .ikPSK2 : .ik
    }

    var sealedKind: Data {
        switch self {
        case .pairing, .powerAction:
            Data()
        case .reconnect:
            Data("vetro-reconnect-v1".utf8)
        case .probe:
            Data("vetro-probe-v1".utf8)
        case .status:
            Data("vetro-status-v1".utf8)
        case .wordLine:
            Data("vetro-words-v1".utf8)
        }
    }

    func requireSealedKind(in clientPayload: Data) throws(NetworkAdapterError) {
        switch self {
        case .pairing, .powerAction:
            return
        case .reconnect, .probe:
            guard clientPayload.isEmpty || clientPayload == sealedKind else {
                throw .noise(.authenticationFailed)
            }
        case .status, .wordLine:
            guard clientPayload == sealedKind else {
                throw .noise(.authenticationFailed)
            }
        }
    }
}

extension PeerTransportKind {
    var noisePrologue: Data {
        switch self {
        case .localNetwork, .tailscaleDirect:
            HostQuicConfiguration.protocolPrologue
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            HostDualWebSocketServer.protocolPrologue
        }
    }
}
