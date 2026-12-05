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
    }

    private(set) var calls: [Call] = []
    private(set) var openNodeSockets = 0
    private let savedStatus: TailnetNodeStatus

    init(savedStatus: TailnetNodeStatus) {
        self.savedStatus = savedStatus
    }

    func start(_: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        calls.append(.start)
        openNodeSockets = max(openNodeSockets, 1)
    }

    func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        return savedStatus
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {
        calls.append(.beginInteractiveLogin)
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        throw .tailscalePeerDenied("the Client node serves no whois for \(remoteAddress)")
    }

    func ping(_ node: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        throw .peerNotFound(node)
    }

    func logout() async throws(TailnetDriverError) {
        calls.append(.logout)
    }

    func stop() async {
        calls.append(.stop)
        openNodeSockets = 0
    }

    func startRelay(tailnetPort _: UInt16, loopbackPort _: UInt16) async throws(TailnetDriverError) {
        throw .relayFailed("the Client node runs no relay")
    }

    nonisolated func tailnetSource(ofLoopbackPort _: UInt16) -> TailnetEndpoint? {
        nil
    }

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

func signedInClientStatus() throws -> TailnetNodeStatus {
    try TailnetNodeStatus(
        backendState: .running,
        signInURL: nil,
        selfNode: TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: "nPhone1CNTRL"),
            nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
            account: TailnetAccount(
                loginName: "alex@example.com",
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

func makeTestClientTailnet(driver: RecordingTailnetNodeDriver) -> ClientTailnet {
    ClientTailnet(
        driver: driver,
        configuration: TailnetNodeConfiguration(
            nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
            stateDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("client-tailnet-tests"),
            stateKey: SymmetricKey(size: .bits256)
        )
    )
}

func makeIsolatedTailnetSettings(hasStoredSignIn: Bool = false) throws -> ClientTailnetSettings {
    let suiteName = "vetro-tailnet-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let settings = ClientTailnetSettings(defaults: defaults)
    settings.setHasStoredSignIn(hasStoredSignIn)
    return settings
}
