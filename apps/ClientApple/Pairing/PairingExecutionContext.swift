import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

struct PairingExecutionContext: Sendable {
    let hostStore: PairedHostStore
    let identityStore: ClientIdentityStore
    let clientName: String
    let nowUnixSeconds: Int64
    let biometricState: Data?
    let enrollBiometricToken: (@Sendable (String) -> Bool)?
    let deleteBiometricToken: (@Sendable (String) -> Void)?
    let hostAddressResolver: ConnectionCheckEngine.HostAddressResolver
    let tailnetDialEndpoint: TailnetDialEndpointResolver
    let transportFactory: QRScannerAdapter.TransportFactory
    let cloudflareAuthProvider: ConnectionCheckEngine.CloudflareAuthProvider
    let dualWSSEndpointResolver: DualWSSEndpointResolver

    init(
        hostStore: PairedHostStore,
        identityStore: ClientIdentityStore,
        clientName: String,
        nowUnixSeconds: Int64,
        biometricState: Data? = nil,
        enrollBiometricToken: (@Sendable (String) -> Bool)? = nil,
        deleteBiometricToken: (@Sendable (String) -> Void)? = nil,
        hostAddressResolver: @escaping ConnectionCheckEngine.HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver = { _ in nil },
        transportFactory: @escaping QRScannerAdapter.TransportFactory = {
            LiveClientTransportSession(clientStaticKey: $0)
        },
        cloudflareAuthProvider: @escaping ConnectionCheckEngine.CloudflareAuthProvider = { _ in .none },
        dualWSSEndpointResolver: @escaping DualWSSEndpointResolver = { route, auth throws(NetworkAdapterError) in
            try DualWebSocketEndpoint(route: route, auth: auth)
        }
    ) {
        self.hostStore = hostStore
        self.identityStore = identityStore
        self.clientName = clientName
        self.nowUnixSeconds = nowUnixSeconds
        self.biometricState = biometricState
        self.enrollBiometricToken = enrollBiometricToken
        self.deleteBiometricToken = deleteBiometricToken
        self.hostAddressResolver = hostAddressResolver
        self.tailnetDialEndpoint = tailnetDialEndpoint
        self.transportFactory = transportFactory
        self.cloudflareAuthProvider = cloudflareAuthProvider
        self.dualWSSEndpointResolver = dualWSSEndpointResolver
    }
}
