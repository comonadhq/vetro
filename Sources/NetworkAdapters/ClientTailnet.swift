import CryptoKit
import Foundation
import Synchronization
import TransportCore

public struct TailnetPeerSnapshot: Equatable, Sendable {
    public let stableNodeID: TailnetStableNodeID
    public let dnsName: String
    public let path: TailnetPeerPath

    public init(stableNodeID: TailnetStableNodeID, dnsName: String, path: TailnetPeerPath) {
        self.stableNodeID = stableNodeID
        self.dnsName = dnsName
        self.path = path
    }
}

/// One status read of the running Client node, with the time of the read.
public struct TailnetStatusSnapshot: Equatable, Sendable {
    public let node: TailnetSelf
    public let homeRelayRegion: String?
    public let peers: [TailnetPeerSnapshot]
    public let readAt: Date

    public init(node: TailnetSelf, homeRelayRegion: String?, peers: [TailnetPeerSnapshot], readAt: Date) {
        self.node = node
        self.homeRelayRegion = homeRelayRegion
        self.peers = peers
        self.readAt = readAt
    }
}

/// The Tailnet Node of the Client. It runs only in the foreground, with Remote access on.
/// `apply` starts it only from a stored sign-in. With none, only `signIn` starts it.
/// A stop keeps the sign-in. A tailnet route dials a loopback packet path to the stable node ID of the Host,
/// so no OS socket goes to a tailnet address.
public actor ClientTailnet {
    private static let loopbackHost = "127.0.0.1"

    private let driver: any TailnetNodeDriver
    private let runtime: TailnetNodeRuntime
    private let now: @Sendable () -> Date
    private let waitClock: TailnetWaitClock
    private var nodeName: TailnetNodeName
    private var command: TailnetNodeCommand = .stop
    private var isSignInRequested = false

    /// Each Sign Out and each state reset calls `renewStateKey`, so the next sign-in uses a new state key.
    public init(
        driver: any TailnetNodeDriver,
        configuration: TailnetNodeConfiguration,
        renewStateKey: @escaping TailnetStateKeyRenewal
    ) {
        self.init(driver: driver, configuration: configuration, polling: .standard, renewStateKey: renewStateKey)
    }

    init(
        driver: any TailnetNodeDriver,
        configuration: TailnetNodeConfiguration,
        polling: TailnetStatusPolling,
        now: @escaping @Sendable () -> Date = { Date() },
        waitClock: TailnetWaitClock = .live,
        renewStateKey: @escaping TailnetStateKeyRenewal = { SymmetricKey(size: .bits256) }
    ) {
        self.driver = driver
        self.now = now
        self.waitClock = waitClock
        nodeName = configuration.nodeName
        runtime = TailnetNodeRuntime(
            driver: driver,
            configuration: configuration,
            polling: polling,
            now: now,
            renewStateKey: renewStateKey
        )
    }

    public static func state(afterFailedStart error: TailnetDriverError) -> TailnetNodeState {
        tailnetNodeState(from: .failure(error), now: Date())
    }

    /// The node states. A start from the stored sign-in is the only start with no sign-in request.
    /// A sign-in URL that the node opens then shows as `signedOut(.keyExpired)`.
    /// It shows as a URL after `signIn` or `useAnotherAccount` asks for a sign-in,
    /// until the node runs. That ends the request.
    public func stateUpdates() async -> AsyncStream<TailnetNodeState> {
        let runtimeStates = await runtime.stateUpdates()
        let (states, continuation) = AsyncStream.makeStream(
            of: TailnetNodeState.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        let forwarding = Task { [weak self] in
            for await state in runtimeStates {
                guard let self else {
                    break
                }
                await continuation.yield(self.present(state))
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in
            forwarding.cancel()
        }
        return states
    }

    public func apply(
        presence: TailnetAppPresence,
        remoteAccessOn: Bool,
        hasStoredSignIn: Bool
    ) async throws(TailnetDriverError) {
        command = clientNodeCommand(TailnetClientContext(presence: presence, isRemoteAccessOn: remoteAccessOn))
        switch command {
        case .run:
            guard hasStoredSignIn else {
                return
            }
            try await runtime.start()
        case .stop:
            isSignInRequested = false
            await runtime.stop()
        }
    }

    public func signIn(nodeName nextName: TailnetNodeName) async throws(TailnetDriverError) {
        try requireRunCommand()
        isSignInRequested = true
        if nextName != nodeName {
            nodeName = nextName
            await runtime.stop()
            await runtime.rename(to: nextName)
        }
        try await startWhileCommanded { () throws(TailnetDriverError) in
            try await runtime.signIn()
        }
    }

    /// Gives each next start `nodeName`. A started node restarts on its state with it,
    /// so it keeps its stable node ID. A stopped or signed-out node stays stopped.
    public func rename(to nextName: TailnetNodeName) async throws(TailnetDriverError) {
        nodeName = nextName
        await runtime.rename(to: nextName)
        switch await runtime.state {
        case .stopped, .signedOut(.notSignedIn):
            return
        case .starting, .signedOut(.keyExpired), .awaitingLogin, .awaitingApproval, .running, .failed:
            break
        }
        await runtime.stop()
        try await startWhileCommanded { () throws(TailnetDriverError) in
            try await runtime.start()
        }
    }

    public func restart() async throws(TailnetDriverError) {
        try requireRunCommand()
        await runtime.stop()
        try await startWhileCommanded { () throws(TailnetDriverError) in
            try await runtime.start()
        }
    }

    /// Stops the node and removes the files in its state directory. The node is then signed out,
    /// so the next sign-in makes a new node with a new stable node ID.
    public func resetState() async throws(TailnetDriverError) {
        try await runtime.reset()
    }

    /// Logs the node out, stops it with each packet path and removes its state files.
    public func signOut() async throws(TailnetSignOutError) {
        isSignInRequested = false
        try await runtime.signOut()
    }

    public func useAnotherAccount() async throws(TailnetDriverError) {
        try requireRunCommand()
        isSignInRequested = true
        try await runtime.logOut()
        try await startWhileCommanded { () throws(TailnetDriverError) in
            try await runtime.signIn()
        }
    }

    private func present(_ state: TailnetNodeState) -> TailnetNodeState {
        switch state {
        case .running:
            isSignInRequested = false
            return state
        case .awaitingLogin:
            return isSignInRequested ? state : .signedOut(.keyExpired)
        case .stopped, .starting, .signedOut, .awaitingApproval, .failed:
            return state
        }
    }

    private func requireRunCommand() throws(TailnetDriverError) {
        guard command == .run else {
            throw .notStarted
        }
    }

    private func startWhileCommanded(
        _ start: () async throws(TailnetDriverError) -> Void
    ) async throws(TailnetDriverError) {
        try await stopUnlessCommanded()
        try await start()
        try await stopUnlessCommanded()
    }

    private func stopUnlessCommanded() async throws(TailnetDriverError) {
        guard command == .run else {
            await runtime.stop()
            throw .notStarted
        }
    }

    public func ping(_ peer: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        guard command == .run else {
            throw .notStarted
        }
        return try await driver.ping(peer)
    }

    /// Waits until the runtime publishes `.running` for a commanded `.run` node, or returns `false` on stop,
    /// failure, sign-out, cancellation, or timeout.
    public func waitUntilRunning(timeoutSeconds: TimeInterval = 3.0) async -> Bool {
        let deadline = waitClock.now() + .seconds(max(0.05, timeoutSeconds))
        return await waitUntilRunning(until: deadline)
    }

    /// Waits until the runtime publishes `.running` before `deadline`, or returns `false` on stop,
    /// failure, sign-out, cancellation, or timeout.
    public func waitUntilRunning(until deadline: ContinuousClock.Instant) async -> Bool {
        while !Task.isCancelled, waitClock.now() < deadline {
            guard command == .run else {
                return false
            }
            switch await present(runtime.state) {
            case .running:
                return !Task.isCancelled && waitClock.now() < deadline
            case .failed, .signedOut, .awaitingLogin, .awaitingApproval:
                return false
            case .stopped, .starting:
                break
            }
            let refreshed = await refreshStatusWithinDeadline(until: deadline)
            guard refreshed, !Task.isCancelled, waitClock.now() < deadline, command == .run else {
                return false
            }
            switch await present(runtime.state) {
            case .running:
                return !Task.isCancelled && waitClock.now() < deadline
            case .failed, .signedOut, .awaitingLogin, .awaitingApproval:
                return false
            case .stopped, .starting:
                break
            }
            let current = waitClock.now()
            guard current < deadline else {
                return false
            }
            try? await waitClock.sleepUntil(min(current + .milliseconds(25), deadline))
        }
        return false
    }

    private func refreshStatusWithinDeadline(until deadline: ContinuousClock.Instant) async -> Bool {
        let runtime = runtime
        let sleepUntil = waitClock.sleepUntil
        let gate = SingleResumeWaiter()
        let refreshTask = Task {
            await runtime.refreshStatusNow()
            gate.resume(with: true)
        }
        let timerTask = Task {
            try? await sleepUntil(deadline)
            gate.resume(with: false)
        }
        let finished = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.install(continuation)
            }
        } onCancel: {
            refreshTask.cancel()
            timerTask.cancel()
            gate.resume(with: false)
        }
        timerTask.cancel()
        if !finished {
            refreshTask.cancel()
        }
        return finished
    }

    public func statusSnapshot() async throws(TailnetDriverError) -> TailnetStatusSnapshot? {
        guard command == .run else {
            return nil
        }
        let status = try await driver.status()
        guard status.backendState == .running, let node = status.selfNode else {
            return nil
        }
        return TailnetStatusSnapshot(
            node: node,
            homeRelayRegion: status.homeRelayRegion,
            peers: status.peers.map { peer in
                TailnetPeerSnapshot(
                    stableNodeID: peer.stableNodeID,
                    dnsName: peer.dnsName,
                    path: classifyPeerPath(peer.pathInput)
                )
            },
            readAt: now()
        )
    }

    /// The loopback endpoint of a packet path to the Host of `route`, or `nil` while the node does not run.
    /// It tries the saved stable node ID first, then the peer that has the MagicDNS name of the route.
    public func dialEndpoint(for route: TailnetRoute, stableNodeID: TailnetStableNodeID?) async -> QuicDialEndpoint? {
        guard command == .run, case .running = await runtime.state else {
            return nil
        }
        if let stableNodeID, let endpoint = await packetPath(to: stableNodeID) {
            return endpoint
        }
        guard let peers = try? await driver.status().peers,
              let named = peers.first(where: { (try? TailnetRoute(magicDNSName: $0.dnsName)) == route }),
              named.stableNodeID != stableNodeID
        else {
            return nil
        }
        return await packetPath(to: named.stableNodeID)
    }

    /// Closes the packet path of an endpoint that `dialEndpoint` gave.
    public func closeDialEndpoint(_ endpoint: QuicDialEndpoint) async {
        await driver.closePacketPath(port: endpoint.port)
    }

    private func packetPath(to peer: TailnetStableNodeID) async -> QuicDialEndpoint? {
        do throws(TailnetDriverError) {
            let port = try await driver.openPacketPath(to: peer)
            return QuicDialEndpoint(host: Self.loopbackHost, port: port)
        } catch {
            return nil
        }
    }
}

/// The tailnet packet paths of one pairing, connect, failover cycle, Connection Check or route test.
/// A transport takes the path that it dials through `transportPath`. `end` closes each path that
/// no transport took, and each path that opens after `end`.
public final class TailnetDialScope: Sendable {
    private struct Paths {
        var open: [QuicDialEndpoint] = []
        var isEnded = false
    }

    private static let resolveLimit = Duration.seconds(45)

    private let resolve: TailnetDialEndpointResolver
    private let close: @Sendable (QuicDialEndpoint) async -> Void
    private let paths = Mutex(Paths())

    public init(
        resolve: @escaping TailnetDialEndpointResolver,
        close: @escaping @Sendable (QuicDialEndpoint) async -> Void
    ) {
        self.resolve = resolve
        self.close = close
    }

    public func dialEndpoint(for route: TailnetRoute) async -> QuicDialEndpoint? {
        let limit = ContinuousClock.now + Self.resolveLimit
        return try? await runWithDeadline(limit) { [self] in
            await openEndpoint(for: route)
        }
    }

    private func openEndpoint(for route: TailnetRoute) async -> QuicDialEndpoint? {
        guard let endpoint = await resolve(route) else {
            return nil
        }
        let isOpen = paths.withLock { paths in
            guard !paths.isEnded else {
                return false
            }
            paths.open.append(endpoint)
            return true
        }
        guard isOpen else {
            await close(endpoint)
            return nil
        }
        return endpoint
    }

    public func transportPath() -> TailnetTransportPath {
        TailnetTransportPath(dials: self)
    }

    public func end() async {
        let left = paths.withLock { paths in
            paths.isEnded = true
            defer { paths.open = [] }
            return paths.open
        }
        for endpoint in left {
            await close(endpoint)
        }
    }

    fileprivate func take(_ endpoint: QuicDialEndpoint) -> Bool {
        paths.withLock { paths in
            guard let index = paths.open.firstIndex(of: endpoint) else {
                return false
            }
            paths.open.remove(at: index)
            return true
        }
    }

    fileprivate func closeTaken(_ endpoint: QuicDialEndpoint) async {
        await close(endpoint)
    }
}

/// The packet path that one transport dials. `use` closes the path of the previous dial and takes
/// the scope path of the next endpoint. `release` closes it when the dial fails or the transport closes.
public actor TailnetTransportPath {
    private let dials: TailnetDialScope
    private var taken: QuicDialEndpoint?

    fileprivate init(dials: TailnetDialScope) {
        self.dials = dials
    }

    public func use(_ endpoint: QuicDialEndpoint?) async {
        await release()
        guard let endpoint, dials.take(endpoint) else {
            return
        }
        taken = endpoint
    }

    public func release() async {
        guard let endpoint = taken else {
            return
        }
        taken = nil
        await dials.closeTaken(endpoint)
    }
}

struct TailnetWaitClock: Sendable {
    let now: @Sendable () -> ContinuousClock.Instant
    let sleepUntil: @Sendable (ContinuousClock.Instant) async throws -> Void

    static let live = Self(
        now: { ContinuousClock.now },
        sleepUntil: { deadline in
            try await Task.sleep(until: deadline)
        }
    )
}

private final class SingleResumeWaiter: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Bool, Never>?
        var result: Bool?
    }

    private let state = Mutex(State())

    func install(_ continuation: CheckedContinuation<Bool, Never>) {
        let immediate = state.withLock { current -> Bool? in
            if let result = current.result {
                return result
            }
            current.continuation = continuation
            return nil
        }
        if let immediate {
            continuation.resume(returning: immediate)
        }
    }

    func resume(with value: Bool) {
        let continuation = state.withLock { current -> CheckedContinuation<Bool, Never>? in
            guard current.result == nil else {
                return nil
            }
            current.result = value
            let waiting = current.continuation
            current.continuation = nil
            return waiting
        }
        continuation?.resume(returning: value)
    }
}
