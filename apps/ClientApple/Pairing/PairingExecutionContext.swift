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
    let hostAllowance: @Sendable (NoisePublicKey) async -> HostAllowance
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
        hostAllowance: @escaping @Sendable (NoisePublicKey) async -> HostAllowance,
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
        self.hostAllowance = hostAllowance
        self.hostAddressResolver = hostAddressResolver
        self.tailnetDialEndpoint = tailnetDialEndpoint
        self.transportFactory = transportFactory
        self.cloudflareAuthProvider = cloudflareAuthProvider
        self.dualWSSEndpointResolver = dualWSSEndpointResolver
    }

    func access(_ route: TransportRoute, toHost hostKey: NoisePublicKey) async -> RouteAccess {
        await routeAccess(route, for: hostAllowance(hostKey))
    }
}
