import CoreFoundation
import CryptoKit
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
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
    private var startGate: HostTestPauseGate?
    private var whoisGate: (address: String, gate: HostBoundedPauseGate)?
    private var logoutFailure: TailnetDriverError?
    private let relaySources: Mutex<[UInt16: TailnetEndpoint]>
    private let scriptedWhois: [String: Result<TailscalePeerIdentity, NetworkAdapterError>]

    init(
        status: Result<TailnetNodeStatus, TailnetDriverError>,
        relaySources: [UInt16: TailnetEndpoint] = [:],
        whoisByAddress: [String: Result<TailscalePeerIdentity, NetworkAdapterError>] = [:]
    ) {
        statusResult = status
        self.relaySources = Mutex(relaySources)
        scriptedWhois = whoisByAddress
    }

    func failLogouts(with error: TailnetDriverError) {
        logoutFailure = error
    }

    func pauseNextStatusRead(on gate: HostTestPauseGate) {
        statusGate = gate
    }

    func pauseNextStart(on gate: HostTestPauseGate) {
        startGate = gate
    }

    func pauseNextWhois(for address: String, on gate: HostBoundedPauseGate) {
        whoisGate = (TailscaleAddressClassifier.normalizeIPAddress(address), gate)
    }

    func setStatus(_ status: Result<TailnetNodeStatus, TailnetDriverError>) {
        statusResult = status
    }

    func pingCounts(of nodes: [TailnetStableNodeID]) -> [Int] {
        nodes.map { node in calls.filter { $0 == .ping(node) }.count }
    }

    func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        calls.append(.start)
        startedNodeNames.append(configuration.nodeName)
        if let gate = startGate {
            startGate = nil
            await gate.pauseOnce()
        }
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
        let normalized = TailscaleAddressClassifier.normalizeIPAddress(remoteAddress)
        if let armed = whoisGate, armed.address == normalized {
            whoisGate = nil
            await armed.gate.pauseOnce()
        }
        if let result = scriptedWhois[normalized] {
            return try result.get()
        }
        throw .tailscalePeerDenied("the fake driver has no peer at \(remoteAddress)")
    }

    func ping(_ node: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        calls.append(.ping(node))
        return .reply(latency: .milliseconds(12))
    }

    func logout() async throws(TailnetDriverError) {
        calls.append(.logout)
        if let logoutFailure {
            throw logoutFailure
        }
    }

    func stop() async {
        calls.append(.stop)
    }

    func startRelay(tailnetPort: UInt16, loopbackPort _: UInt16) async throws(TailnetDriverError) {
        calls.append(.startRelay(tailnetPort: tailnetPort))
    }

    nonisolated func tailnetSource(ofLoopbackPort port: UInt16) -> TailnetEndpoint? {
        relaySources.withLock { $0[port] }
    }

    func closeFlow(loopbackPort _: UInt16, peer _: TailnetEndpoint) async {}

    func openPacketPath(to node: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 {
        throw .peerNotFound(node)
    }

    func closePacketPath(port _: UInt16) async {}

    func closeRelays() async {
        calls.append(.closeRelays)
    }
}

actor HostLoadGatedPeerStore: PeerStore {
    private let peers = InMemoryPeerStore()
    private var loadGate: HostTestPauseGate?

    func pauseNextLoad(on gate: HostTestPauseGate) {
        loadGate = gate
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        if let gate = loadGate {
            loadGate = nil
            await gate.pauseOnce()
        }
        return try await peers.loadPeers()
    }

    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        try await peers.savePeer(peer)
    }

    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        try await peers.updateTailnetNodeID(nodeID, ofPeerWith: publicKey)
    }

    func clearTailnetNodeIDs() async throws(NetworkAdapterError) {
        try await peers.clearTailnetNodeIDs()
    }

    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        try await peers.revokePeer(publicKey: publicKey)
    }

    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        try await peers.containsPeer(publicKey: publicKey)
    }
}

func everyHostLoopbackPort(from address: String) -> [UInt16: TailnetEndpoint] {
    let source = TailnetEndpoint(address: address, port: 41641)
    return Dictionary(uniqueKeysWithValues: (1 ... UInt16.max).map { ($0, source) })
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
        ),
        renewStateKey: { SymmetricKey(size: .bits256) }
    )
}

func makeHostTailnetStateDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(path: "vetro-host-tailnet-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    try Data("VTS1 sealed".utf8).write(to: directory.appending(path: "vetro-node.state"))
    return directory
}

func makePrivateHostTailnetSettings() -> HostTailnetSettings {
    .inMemory()
}

func sampleTunnelToken(_ secret: String) -> String {
    let value = Data(secret.utf8).base64EncodedString()
    return Data(#"{"a":"account","t":"5f4f1f2e-4c6b-4b67-9a53-0f3e6d1c2b7a","s":"\#(value)"}"#.utf8)
        .base64EncodedString()
}

func makeIsolatedHostTailnetSettings(hasStoredSignIn: Bool = false) throws -> HostTailnetSettings {
    let settings = HostTailnetSettings.inMemory()
    if hasStoredSignIn {
        settings.setHasStoredSignIn(true)
    }
    return settings
}

func withPrivateTestDefaults<T>(
    prefix: String,
    _ body: (UserDefaults) throws -> T
) throws -> T {
    let suiteName = "\(prefix)-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { removePrivateTestDefaults(defaults, suiteName: suiteName) }
    return try body(defaults)
}

@MainActor
func withPrivateTestDefaults<T>(
    prefix: String,
    _ body: @MainActor (UserDefaults) async throws -> T
) async throws -> T {
    let suiteName = "\(prefix)-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { removePrivateTestDefaults(defaults, suiteName: suiteName) }
    return try await body(defaults)
}

func removePrivateTestDefaults(_ defaults: UserDefaults, suiteName: String) {
    defaults.removePersistentDomain(forName: suiteName)
    CFPreferencesAppSynchronize(suiteName as CFString)
    let plistURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Preferences", isDirectory: true)
        .appendingPathComponent("\(suiteName).plist")
    try? FileManager.default.removeItem(at: plistURL)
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

func makePairedPeer(name: String, tailnetNodeID: TailnetStableNodeID?, pairedAt: Int64 = 1) -> PairedPeer {
    let publicKey = NoisePrivateKey().publicKey
    return PairedPeer(
        id: String(publicKey.hexString.prefix(16)),
        name: name,
        publicKey: publicKey,
        pairedAtUnixSeconds: pairedAt,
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

final class HostManualClock: Clock {
    struct Instant: InstantProtocol {
        let offset: Duration

        func advanced(by duration: Duration) -> Self {
            Self(offset: offset + duration)
        }

        func duration(to other: Self) -> Duration {
            other.offset - offset
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.offset < rhs.offset
        }
    }

    private struct Sleeper {
        let id: UUID
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct SleepCountWaiter {
        let count: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private enum Registration {
        case cancelled
        case due([SleepCountWaiter])
        case waiting([SleepCountWaiter])
    }

    private struct State {
        var now = Instant(offset: .zero)
        var sleepers: [Sleeper] = []
        var sleepCount = 0
        var sleepCountWaiters: [SleepCountWaiter] = []
    }

    private let state = Mutex(State())

    var now: Instant {
        state.withLock { $0.now }
    }

    var minimumResolution: Duration {
        .zero
    }

    var pendingDeadlines: [Duration] {
        state.withLock { $0.sleepers.map(\.deadline.offset) }
    }

    func sleep(until deadline: Instant, tolerance _: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let registration = state.withLock { state -> Registration in
                    guard !Task.isCancelled else {
                        return .cancelled
                    }
                    state.sleepCount += 1
                    let reached = state.sleepCountWaiters.filter { $0.count <= state.sleepCount }
                    state.sleepCountWaiters.removeAll { $0.count <= state.sleepCount }
                    guard deadline > state.now else {
                        return .due(reached)
                    }
                    state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return .waiting(reached)
                }
                switch registration {
                case .cancelled:
                    continuation.resume(throwing: CancellationError())
                case let .due(reached):
                    reached.forEach { $0.continuation.resume() }
                    continuation.resume()
                case let .waiting(reached):
                    reached.forEach { $0.continuation.resume() }
                }
            }
        } onCancel: {
            let cancelled = state.withLock { state -> Sleeper? in
                guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else {
                    return nil
                }
                return state.sleepers.remove(at: index)
            }
            cancelled?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { state -> [Sleeper] in
            state.now = state.now.advanced(by: duration)
            let now = state.now
            let due = state.sleepers.filter { $0.deadline <= now }
            state.sleepers.removeAll { $0.deadline <= now }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }

    func waitForSleeps(_ count: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let isReached = state.withLock { state -> Bool in
                guard state.sleepCount < count else {
                    return true
                }
                state.sleepCountWaiters.append(SleepCountWaiter(count: count, continuation: continuation))
                return false
            }
            if isReached {
                continuation.resume()
            }
        }
    }
}

@MainActor
func makeTestLifecycleStore(
    startsWithMac: any HostLaunchAtStartupManaging = InertLaunchAtStartupManager()
) -> HostAppLifecycleStore {
    HostAppLifecycleStore(
        releaseVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "42"),
        updateController: HostAppBootstrap.makeInitialUpdateController(userDefaults: nil),
        launchAtStartupManager: startsWithMac
    )
}
