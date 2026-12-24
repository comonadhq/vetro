import CryptoKit
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

actor RecordingTailnetNodeDriver: TailnetNodeDriver {
    enum Call: Equatable, Sendable {
        case start
        case beginInteractiveLogin
        case logout
        case stop
        case openPacketPath(TailnetStableNodeID)
        case closePacketPath(port: UInt16)
        case ping(TailnetStableNodeID)
    }

    private(set) var calls: [Call] = []
    private(set) var startedNodeNames: [String] = []
    private(set) var openNodeSockets = 0
    private var savedStatus: TailnetNodeStatus
    private let addressAfterPing: String?
    private let startError: TailnetDriverError?
    private var pingedNodes: Set<TailnetStableNodeID> = []
    private var stopGate: FailoverStepGate?

    init(savedStatus: TailnetNodeStatus, addressAfterPing: String? = nil, startError: TailnetDriverError? = nil) {
        self.savedStatus = savedStatus
        self.addressAfterPing = addressAfterPing
        self.startError = startError
    }

    func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        calls.append(.start)
        startedNodeNames.append(configuration.nodeName.rawValue)
        if let startError {
            throw startError
        }
        openNodeSockets = max(openNodeSockets, 1)
    }

    func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        guard let addressAfterPing else {
            return savedStatus
        }
        return TailnetNodeStatus(
            backendState: savedStatus.backendState,
            signInURL: savedStatus.signInURL,
            selfNode: savedStatus.selfNode,
            homeRelayRegion: savedStatus.homeRelayRegion,
            peers: savedStatus.peers.map { peer in
                guard pingedNodes.contains(peer.stableNodeID) else {
                    return peer
                }
                return TailnetPeerStatus(
                    stableNodeID: peer.stableNodeID,
                    hostName: peer.hostName,
                    dnsName: peer.dnsName,
                    pathInput: TailnetPeerPathInput(
                        isOnline: peer.pathInput.isOnline,
                        currentAddress: addressAfterPing,
                        peerRelayAddress: peer.pathInput.peerRelayAddress,
                        isActive: peer.pathInput.isActive
                    ),
                    lastPing: .reply(latency: .milliseconds(12))
                )
            }
        )
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {
        calls.append(.beginInteractiveLogin)
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        throw .tailscalePeerDenied("the Client node serves no whois for \(remoteAddress)")
    }

    func ping(_ node: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        calls.append(.ping(node))
        guard savedStatus.peers.contains(where: { $0.stableNodeID == node }) else {
            throw .peerNotFound(node)
        }
        pingedNodes.insert(node)
        return .reply(latency: .milliseconds(12))
    }

    func logout() async throws(TailnetDriverError) {
        calls.append(.logout)
    }

    func report(_ status: TailnetNodeStatus) {
        savedStatus = status
    }

    func holdNextStop(on gate: FailoverStepGate) {
        stopGate = gate
    }

    func stop() async {
        calls.append(.stop)
        openNodeSockets = 0
        if let gate = stopGate {
            stopGate = nil
            await gate.enterAndWait()
        }
    }

    func startRelay(tailnetPort _: UInt16, loopbackPort _: UInt16) async throws(TailnetDriverError) {
        throw .relayFailed("the Client node runs no relay")
    }

    nonisolated func tailnetSource(ofLoopbackPort _: UInt16) -> TailnetEndpoint? {
        nil
    }

    func closeFlow(loopbackPort _: UInt16, peer _: TailnetEndpoint) async {}

    func openPacketPath(to node: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 {
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        calls.append(.openPacketPath(node))
        openNodeSockets += 1
        return 50001
    }

    func closePacketPath(port: UInt16) async {
        calls.append(.closePacketPath(port: port))
        if openNodeSockets > 1 {
            openNodeSockets -= 1
        }
    }

    func closeRelays() async {}
}

func signedInClientStatus(loginName: String = "alex@example.com") throws -> TailnetNodeStatus {
    try TailnetNodeStatus(
        backendState: .running,
        signInURL: nil,
        selfNode: TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: "nPhone1CNTRL"),
            nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
            account: TailnetAccount(
                loginName: loginName,
                tailnetName: "example.com",
                magicDNSSuffix: "tail1a2b3.ts.net"
            ),
            addresses: ["100.80.12.20"],
            keyExpiry: nil
        ),
        homeRelayRegion: "lhr",
        peers: [
            TailnetPeerStatus(
                stableNodeID: TailnetStableNodeID(validating: "nStudio1CNTRL"),
                hostName: "studio",
                dnsName: "studio-vetro.tail1a2b3.ts.net.",
                pathInput: TailnetPeerPathInput(
                    isOnline: true,
                    currentAddress: "203.0.113.7:41641",
                    peerRelayAddress: nil,
                    isActive: false
                ),
                lastPing: nil
            )
        ]
    )
}

func makeTestClientTailnet(
    driver: any TailnetNodeDriver,
    stateDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("client-tailnet-tests")
) -> ClientTailnet {
    ClientTailnet(
        driver: driver,
        configuration: TailnetNodeConfiguration(
            nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
            stateDirectory: stateDirectory,
            stateKey: SymmetricKey(size: .bits256)
        ),
        renewStateKey: { SymmetricKey(size: .bits256) }
    )
}

func makeNodeStateDirectoryWithStateFile() throws -> (directory: URL, stateFile: URL) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("client-tailnet-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let stateFile = directory.appendingPathComponent("tailscaled.state")
    try Data("sealed node state".utf8).write(to: stateFile)
    return (directory, stateFile)
}

func expiredClientStatus(signInURL: URL) throws -> TailnetNodeStatus {
    let signedIn = try signedInClientStatus()
    let node = try #require(signedIn.selfNode)
    return TailnetNodeStatus(
        backendState: .needsLogin,
        signInURL: signInURL,
        selfNode: TailnetSelf(
            stableNodeID: node.stableNodeID,
            nodeName: node.nodeName,
            account: node.account,
            addresses: node.addresses,
            keyExpiry: Date(timeIntervalSince1970: 1_700_000_000)
        ),
        homeRelayRegion: signedIn.homeRelayRegion,
        peers: signedIn.peers
    )
}

func makeIsolatedTailnetSettings(hasStoredSignIn: Bool = false) throws -> ClientTailnetSettings {
    let suiteName = "vetro-tailnet-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let settings = ClientTailnetSettings(defaults: defaults)
    settings.setHasStoredSignIn(hasStoredSignIn)
    return settings
}
