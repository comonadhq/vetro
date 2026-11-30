import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters

struct TransportPairingParameters: Sendable {
    let host: String
    let port: UInt16
    let hostPublicKey: NoisePublicKey
    let preSharedKey: NoisePreSharedKey
    let clientName: String
}

protocol ClientTransportSession: Sendable {
    func pair(
        parameters: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String

    func connect(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError)
    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame
    func close() async
}

extension ClientQuicTransport: ClientTransportSession {
    func pair(
        parameters: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        try await pair(
            host: parameters.host,
            port: parameters.port,
            hostPublicKey: parameters.hostPublicKey,
            preSharedKey: parameters.preSharedKey,
            clientName: parameters.clientName,
            onProvisionalSAS: onProvisionalSAS
        )
    }
}
