import CryptoKit
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore

actor FakeTailnetNodeDriver: TailnetNodeDriver {
    enum Call: Equatable, Sendable {
        case start(TailnetNodeConfiguration)
        case status
        case beginInteractiveLogin
        case whois(remoteAddress: String)
        case ping(TailnetStableNodeID)
        case logout
        case stop
        case startRelay(tailnetPort: UInt16, loopbackPort: UInt16)
        case closeFlow(loopbackPort: UInt16, peer: TailnetEndpoint)
        case openPacketPath(TailnetStableNodeID)
        case closePacketPath(port: UInt16)
        case closeRelays

        var closedFlowPort: UInt16? {
            if case let .closeFlow(loopbackPort, _) = self {
                loopbackPort
            } else {
                nil
            }
        }
    }

    enum HeldCall: Hashable, Sendable {
        case start
        case beginInteractiveLogin
        case whois
        case logout
        case stop
        case startRelay
        case closeRelays
    }

    static let stoppedStatus = TailnetNodeStatus(
        backendState: .stopped,
        signInURL: nil,
        selfNode: nil,
        homeRelayRegion: nil,
        peers: []
    )

    private(set) var calls: [Call] = []
    private(set) var openNodeSockets = 0
    private(set) var openPacketPathPorts: [UInt16] = []
    private var packetPathOpens: [TailnetStableNodeID: UInt16] = [:]
    private var armedHolds: Set<HeldCall> = []
    private var lastArmedHold: HeldCall?
    private var holdArrivals: [HeldCall: CheckedContinuation<Void, Never>] = [:]
    private var holdReleases: [HeldCall: CheckedContinuation<Void, Never>] = [:]
    private var scriptedStatus: TailnetNodeStatus
    private var pingResults: [TailnetStableNodeID: TailnetPingResult] = [:]
    private var packetPathPorts: [TailnetStableNodeID: UInt16] = [:]
    private var peerLookups: [String: Result<TailscalePeerIdentity, NetworkAdapterError>] = [:]
    private var logoutFailure: TailnetDriverError?
    private var gatesStatusReads = false
    private var waitingStatusRead: CheckedContinuation<Result<TailnetNodeStatus, TailnetDriverError>, Never>?
    private var statusReadArrival: CheckedContinuation<Void, Never>?
    private var flowCloseWaiters: [UInt16: [CheckedContinuation<Void, Never>]] = [:]
    private let relaySources: Mutex<[UInt16: TailnetEndpoint]>
    private let classified = Mutex<Set<UInt16>>([])

    init(
        status: TailnetNodeStatus = FakeTailnetNodeDriver.stoppedStatus,
        relaySources: [UInt16: TailnetEndpoint] = [:]
    ) {
        scriptedStatus = status
        self.relaySources = Mutex(relaySources)
    }

    nonisolated var classifiedPorts: Set<UInt16> {
        classified.withLock { $0 }
    }

    nonisolated func reassignRelaySources(_ sources: [UInt16: TailnetEndpoint]) {
        relaySources.withLock { $0 = sources }
    }

    var whoisCount: Int {
        calls.count { call in
            if case .whois = call {
                true
            } else {
                false
            }
        }
    }

    var lastStartedStateKey: SymmetricKey? {
        calls.compactMap { call in
            if case let .start(configuration) = call {
                configuration.stateKey
            } else {
                nil
            }
        }.last
    }

    func scriptStatus(_ status: TailnetNodeStatus) {
        scriptedStatus = status
    }

    func scriptPing(_ result: TailnetPingResult, for node: TailnetStableNodeID) {
        pingResults[node] = result
    }

    func scriptPacketPath(loopbackPort: UInt16, for node: TailnetStableNodeID) {
        packetPathPorts[node] = loopbackPort
    }

    func scriptWhois(_ identity: TailscalePeerIdentity, for remoteAddress: String) {
        peerLookups[remoteAddress] = .success(identity)
    }

    func scriptWhoisFailure(_ error: NetworkAdapterError, for remoteAddress: String) {
        peerLookups[remoteAddress] = .failure(error)
    }

    func scriptLogoutFailure(_ error: TailnetDriverError?) {
        logoutFailure = error
    }

    func gateStatusReads() {
        gatesStatusReads = true
    }

    func untilStatusReadWaits() async {
        guard waitingStatusRead == nil else {
            return
        }
        await withCheckedContinuation { statusReadArrival = $0 }
    }

    func answerStatusRead(_ answer: Result<TailnetNodeStatus, TailnetDriverError>) async {
        await untilStatusReadWaits()
        let read = waitingStatusRead
        waitingStatusRead = nil
        read?.resume(returning: answer)
    }

    func holdNext(_ call: HeldCall) {
        armedHolds.insert(call)
        lastArmedHold = call
    }

    func untilHeld() async {
        if let lastArmedHold {
            await untilHeld(lastArmedHold)
        }
    }

    func untilHeld(_ call: HeldCall) async {
        guard holdReleases[call] == nil else {
            return
        }
        await withCheckedContinuation { holdArrivals[call] = $0 }
    }

    func releaseHeld() {
        if let lastArmedHold {
            releaseHeld(lastArmedHold)
        }
    }

    func releaseHeld(_ call: HeldCall) {
        holdReleases.removeValue(forKey: call)?.resume()
    }

    private func pauseIfHeld(_ call: HeldCall) async {
        guard armedHolds.remove(call) != nil else {
            return
        }
        holdArrivals.removeValue(forKey: call)?.resume()
        await withCheckedContinuation { holdReleases[call] = $0 }
    }

    func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        calls.append(.start(configuration))
        await pauseIfHeld(.start)
        openNodeSockets = max(openNodeSockets, 1)
    }

    func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        calls.append(.status)
        guard gatesStatusReads else {
            return scriptedStatus
        }
        let answer = await withCheckedContinuation { read in
            waitingStatusRead = read
            statusReadArrival?.resume()
            statusReadArrival = nil
        }
        return try answer.get()
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {
        calls.append(.beginInteractiveLogin)
        await pauseIfHeld(.beginInteractiveLogin)
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        calls.append(.whois(remoteAddress: remoteAddress))
        await pauseIfHeld(.whois)
        guard let lookup = peerLookups[remoteAddress] else {
            throw .tailscalePeerDenied("fake whois has no peer for \(remoteAddress)")
        }
        return try lookup.get()
    }

    func ping(_ node: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        calls.append(.ping(node))
        guard let result = pingResults[node] else {
            throw .peerNotFound(node)
        }
        return result
    }

    func logout() async throws(TailnetDriverError) {
        calls.append(.logout)
        await pauseIfHeld(.logout)
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        if let logoutFailure {
            throw logoutFailure
        }
    }

    func stop() async {
        calls.append(.stop)
        await pauseIfHeld(.stop)
        openNodeSockets = 0
        openPacketPathPorts = []
        gatesStatusReads = false
        waitingStatusRead?.resume(returning: .failure(.notStarted))
        waitingStatusRead = nil
    }

    func startRelay(tailnetPort: UInt16, loopbackPort: UInt16) async throws(TailnetDriverError) {
        calls.append(.startRelay(tailnetPort: tailnetPort, loopbackPort: loopbackPort))
        await pauseIfHeld(.startRelay)
    }

    nonisolated func tailnetSource(ofLoopbackPort port: UInt16) -> TailnetEndpoint? {
        classified.withLock { _ = $0.insert(port) }
        return relaySources.withLock { $0[port] }
    }

    func closeFlow(loopbackPort: UInt16, peer: TailnetEndpoint) async {
        calls.append(.closeFlow(loopbackPort: loopbackPort, peer: peer))
        for waiter in flowCloseWaiters.removeValue(forKey: loopbackPort) ?? [] {
            waiter.resume()
        }
    }

    func untilFlowCloses(loopbackPort: UInt16) async {
        guard !calls.contains(where: { $0.closedFlowPort == loopbackPort }) else {
            return
        }
        await withCheckedContinuation { flowCloseWaiters[loopbackPort, default: []].append($0) }
    }

    func openPacketPath(to node: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 {
        calls.append(.openPacketPath(node))
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        guard let firstPort = packetPathPorts[node] else {
            throw .peerNotFound(node)
        }
        let opens = packetPathOpens[node, default: 0]
        packetPathOpens[node] = opens + 1
        let port = firstPort + opens
        openNodeSockets += 1
        openPacketPathPorts.append(port)
        return port
    }

    func closePacketPath(port: UInt16) async {
        calls.append(.closePacketPath(port: port))
        guard let index = openPacketPathPorts.firstIndex(of: port) else {
            return
        }
        openPacketPathPorts.remove(at: index)
        openNodeSockets -= 1
    }

    func closeRelays() async {
        calls.append(.closeRelays)
        await pauseIfHeld(.closeRelays)
    }
}

func everyLoopbackPort(from address: String) -> [UInt16: TailnetEndpoint] {
    let source = TailnetEndpoint(address: address, port: 41641)
    return Dictionary(uniqueKeysWithValues: (1 ... UInt16.max).map { ($0, source) })
}
