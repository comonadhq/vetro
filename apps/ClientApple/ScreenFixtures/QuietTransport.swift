#if DEBUG
    import CoreProtocol
    import CryptoNoise
    import Foundation
    import Network
    import NetworkAdapters

    struct QuietTransport: ClientTransportSession {
        func pair(
            parameters _: TransportPairingParameters,
            onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
        ) async throws(NetworkAdapterError) -> String {
            throw .connectionClosed
        }

        func pair(
            dualWSSEndpoint _: DualWebSocketEndpoint,
            hostPublicKey _: NoisePublicKey,
            preSharedKey _: NoisePreSharedKey,
            clientName _: String,
            onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
        ) async throws(NetworkAdapterError) -> String {
            throw .connectionClosed
        }

        func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError)
            -> String {
            throw .connectionClosed
        }

        func connect(
            host _: String,
            port _: UInt16,
            hostPublicKey _: NoisePublicKey
        ) async throws(NetworkAdapterError) -> String {
            throw .connectionClosed
        }

        func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {}

        func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
            throw .connectionClosed
        }

        func close() async {}
    }
#endif
