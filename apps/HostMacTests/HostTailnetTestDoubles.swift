import CryptoKit
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

actor HostFakeTailnetDriver: TailnetNodeDriver {
    enum Call: Equatable, Sendable {
        case start
        case status
        case beginInteractiveLogin
        case ping(TailnetStableNodeID)
        case logout
        case stop
        case startRelay(tailnetPort: UInt16)
        case closeRelays
    }

    private(set) var calls: [Call] = []
    private(set) var startedNodeNames: [TailnetNodeName] = []
    private var statusResult: Result<TailnetNodeStatus, TailnetDriverError>
    private var statusGate: HostTestPauseGate?

    init(status: Result<TailnetNodeStatus, TailnetDriverError>) {
        statusResult = status
    }

    func pauseNextStatusRead(on gate: HostTestPauseGate) {
        statusGate = gate
    }

    func setStatus(_ status: Result<TailnetNodeStatus, TailnetDriverError>) {
        statusResult = status
    }

    func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        calls.append(.start)
        startedNodeNames.append(configuration.nodeName)
    }

    func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        calls.append(.status)
        if let gate = statusGate {
            statusGate = nil
            await gate.pauseOnce()
        }
        return try statusResult.get()
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {
        calls.append(.beginInteractiveLogin)
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        throw .tailscalePeerDenied("the fake driver has no peer at \(remoteAddress)")
    }

    func ping(_ node: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        calls.append(.ping(node))
        return .reply(latency: .milliseconds(12))
    }

    func logout() async throws(TailnetDriverError) {
        calls.append(.logout)
    }

    func stop() async {
        calls.append(.stop)
    }

    func startRelay(tailnetPort: UInt16, loopbackPort _: UInt16) async throws(TailnetDriverError) {
        calls.append(.startRelay(tailnetPort: tailnetPort))
    }

    nonisolated func tailnetSource(ofLoopbackPort _: UInt16) -> TailnetEndpoint? {
        nil
    }

    func closeFlow(remoteAddress _: String) async {}

    func openPacketPath(to node: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 {
        throw .peerNotFound(node)
    }

    func closePacketPath(port _: UInt16) async {}

    func closeRelays() async {
        calls.append(.closeRelays)
    }
}

func makeFakeHostTailnet(
    driver: HostFakeTailnetDriver,
    stateDirectory: URL = FileManager.default.temporaryDirectory
        .appending(path: "vetro-host-tailnet-\(UUID().uuidString)")
) -> HostTailnet {
    HostTailnet(
        driver: driver,
        configuration: TailnetNodeConfiguration(
            nodeName: .vetroNode(deviceName: "Studio Mac"),
            stateDirectory: stateDirectory,
            stateKey: SymmetricKey(size: .bits256)
        )
    )
}

func makeIsolatedHostTailnetSettings(hasStoredSignIn: Bool = false) throws -> HostTailnetSettings {
    let defaults = try #require(UserDefaults(suiteName: "vetro-host-tailnet-tests-\(UUID().uuidString)"))
    let settings = HostTailnetSettings(defaults: defaults)
    settings.setHasStoredSignIn(hasStoredSignIn)
    return settings
}

func makeTailnetSelf(
    nodeName: String = "studio-vetro",
    magicDNSSuffix: String = "tail1a2b3.ts.net",
    stableNodeID: String = "nStudio1CNTRL",
    loginName: String = "owner@example.com",
    keyExpiry: Date? = nil
) throws -> TailnetSelf {
    try TailnetSelf(
        stableNodeID: TailnetStableNodeID(validating: stableNodeID),
        nodeName: TailnetNodeName(validating: nodeName),
        account: TailnetAccount(loginName: loginName, tailnetName: "example.com", magicDNSSuffix: magicDNSSuffix),
        addresses: ["fd7a:115c:a1e0::1", "100.64.0.1"],
        keyExpiry: keyExpiry
    )
}

func makeRunningTailnetStatus(
    selfNode: TailnetSelf,
    homeRelayRegion: String? = "lhr",
    peers: [TailnetPeerStatus] = []
) -> TailnetNodeStatus {
    TailnetNodeStatus(
        backendState: .running,
        signInURL: nil,
        selfNode: selfNode,
        homeRelayRegion: homeRelayRegion,
        peers: peers
    )
}

func makePairedPeer(name: String, tailnetNodeID: TailnetStableNodeID?) -> PairedPeer {
    let publicKey = NoisePrivateKey().publicKey
    return PairedPeer(
        id: String(publicKey.hexString.prefix(16)),
        name: name,
        publicKey: publicKey,
        pairedAtUnixSeconds: 1,
        tailnetNodeID: tailnetNodeID
    )
}

let signedOutTailnetStatus = TailnetNodeStatus(
    backendState: .needsLogin,
    signInURL: nil,
    selfNode: nil,
    homeRelayRegion: nil,
    peers: []
)
