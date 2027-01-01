import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

struct LineMac: Sendable {
    static let listening = Self.make { try MacEar.State(language: "en-US", sentence: 1, show: .listening) }
    static let words = Self.make { try HeardWords(sentence: 1, text: "Open Notes", isFinal: false) }
    static let finalWords = Self.make { try HeardWords(sentence: 1, text: "Open Notes", isFinal: true) }

    final class Count: Sendable {
        private let value = Mutex(0)

        func add() {
            value.withLock { $0 += 1 }
        }

        func withLock<Value>(_ read: (inout Int) -> Value) -> Value {
            value.withLock { read(&$0) }
        }
    }

    let hostKey: NoisePrivateKey
    let phoneKey: NoisePrivateKey
    let padKey: NoisePrivateKey
    let arbiter: HostSessionArbiter
    let server: HostQuicServer
    let port: UInt16
    let connectedSessions = Count()
    let powerCalls = Count()
    let lineCount = Count()
    private let lines = LineInbox()

    static func start(
        takesWords: Bool = true,
        handshakeSeconds: TimeInterval = 5,
        timing: WordLineTiming = WordLineTiming()
    ) async throws -> Self {
        let (hostKey, phoneKey, padKey) = (NoisePrivateKey(), NoisePrivateKey(), NoisePrivateKey())
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [phoneKey, padKey].map {
                PairedPeer(
                    id: String($0.publicKey.hexString.prefix(16)),
                    name: "iPhone",
                    publicKey: $0.publicKey,
                    pairedAtUnixSeconds: 1000
                )
            }),
            controlHeartbeatPolicy: .disabled
        )
        let server = HostQuicServer(
            arbiter: arbiter,
            configuration: HostQuicConfiguration(handshakeTimeoutSeconds: handshakeSeconds)
        )
        let port = try await server.listen(port: 0)
        let mac = Self(
            hostKey: hostKey,
            phoneKey: phoneKey,
            padKey: padKey,
            arbiter: arbiter,
            server: server,
            port: port
        )
        await arbiter.setSessionEventHandler { [connected = mac.connectedSessions] event in
            if case .connected = event { connected.add() }
        }
        await arbiter.setPowerActionHandler { [calls = mac.powerCalls] request in
            calls.add()
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        if takesWords {
            await mac.takeWords(timing: timing)
        }
        return mac
    }

    private init(
        hostKey: NoisePrivateKey,
        phoneKey: NoisePrivateKey,
        padKey: NoisePrivateKey,
        arbiter: HostSessionArbiter,
        server: HostQuicServer,
        port: UInt16
    ) {
        (self.hostKey, self.phoneKey, self.padKey) = (hostKey, phoneKey, padKey)
        (self.arbiter, self.server, self.port) = (arbiter, server, port)
    }

    func takeWords(timing: WordLineTiming = WordLineTiming()) async {
        await arbiter.setWordLineHandler({ [lines, lineCount] line in
            lineCount.add()
            await lines.holdUntilTheEnd(line)
        }, timing: timing)
    }

    func nextLine() async -> HostWordLine? {
        await lines.next()
    }

    func openLine(
        from key: NoisePrivateKey? = nil,
        timing: WordLineTiming = WordLineTiming()
    ) async throws -> WordLine<PhoneWords, MacEar> {
        let phone = ClientQuicTransport(clientStaticKey: key ?? phoneKey)
        return try await phone.openWordLine(
            endpoint: phone.quicEndpoint(host: "127.0.0.1", port: port),
            hostPublicKey: hostKey.publicKey,
            timeoutSeconds: 5,
            timing: timing
        )
    }

    func answer(to key: NoisePrivateKey) async -> WordLineAnswer {
        await WordLineClient(
            clientStaticKey: key,
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { _ in nil }
        ).open(routes: [.localNetwork(host: "127.0.0.1", port: port)], hostPublicKey: hostKey.publicKey)
    }

    func waitForNoLine() async throws {
        try await waitForNetworkTestCondition(label: "The Mac has no open line") {
            await arbiter.wordLines.open == nil
        }
    }

    func errorOfTheMac(
        sealed: Data,
        header: (Data) -> HandshakeClientMessage,
        over transport: PeerTransportKind = .localNetwork
    ) async -> NetworkAdapterError? {
        let listenerID = UUID()
        await arbiter.registerListenerEpoch(1, for: listenerID)
        do throws(NetworkAdapterError) {
            let phone = ClientQuicTransport(clientStaticKey: phoneKey)
            var initiator = try await phone.makeInitiator(
                pattern: .ik,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: nil
            )
            let message = try await phone.writeInitiatorMessage1(&initiator, payload: sealed)
            _ = try await arbiter.authenticateClientMessage(
                header(message),
                routeContext: PeerRouteContext(
                    listenerID: listenerID,
                    acceptedEpoch: 1,
                    transportKind: transport,
                    remoteAddress: nil,
                    tailscalePeerIdentity: nil,
                    tailscaleLocalAPIGeneration: nil,
                    requiresQuickTunnelApproval: false
                ),
                on: UnusedPowerActionWireChannel()
            )
            return nil
        } catch {
            return error
        }
    }

    private static func make<Value>(_ value: () throws -> Value) -> Value {
        do {
            return try value()
        } catch {
            preconditionFailure("\(error)")
        }
    }
}

final class SlowClosingChannel: HostSessionWireChannel {
    private let farewell: @Sendable () -> Void
    private let closing: @Sendable () async -> Void

    init(farewell: @escaping @Sendable () -> Void = {}, closing: @escaping @Sendable () async -> Void = {}) {
        self.farewell = farewell
        self.closing = closing
    }

    func closeWithFinalFrame(_: Data) async {
        farewell()
    }

    func sendHandshakeBytes(_: Data) async throws(NetworkAdapterError) {}

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        throw .connectionClosed
    }

    func sendEncryptedFrame(
        _: Data,
        performAuthorizedSubmit _: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        false
    }

    func sendSelectedEncryptedFrame(_: @escaping SelectedCiphertextSubmit) async throws(NetworkAdapterError) {}

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        throw .connectionClosed
    }

    func setDisconnectHandler(_: (@Sendable () -> Void)?) async {}

    func close() async {
        await closing()
    }
}

extension HostSessionArbiter {
    func holdASend(on channel: any HostSessionWireChannel) throws -> UUID {
        let session = try #require(activeConnection)
        activeConnection = ActiveConnection(
            id: session.id,
            listenerID: session.listenerID,
            listenerEpoch: session.listenerEpoch,
            peerPublicKey: session.peerPublicKey,
            revocationGeneration: session.revocationGeneration,
            channel: channel,
            mediaSender: nil,
            transport: session.transport,
            stateMachine: session.stateMachine,
            shortAuthenticationString: session.shortAuthenticationString,
            transportKind: session.transportKind,
            remoteAddress: nil,
            tailscalePeerIdentity: nil,
            tailscalePolicyGeneration: session.tailscalePolicyGeneration,
            tailscaleLocalAPIGeneration: nil
        )
        inFlightControlSends.insert(session.id)
        return session.id
    }

    func openLine(of key: NoisePublicKey, on channel: any HostSessionWireChannel) throws {
        let session = try #require(activeConnection)
        wordLines.open = HostWordLines.Open(
            id: UUID(),
            peerPublicKey: key,
            route: PeerRouteContext(
                listenerID: session.listenerID,
                acceptedEpoch: session.listenerEpoch,
                transportKind: .localNetwork,
                remoteAddress: nil,
                tailscalePeerIdentity: nil,
                tailscaleLocalAPIGeneration: nil,
                requiresQuickTunnelApproval: false
            ),
            link: WordLineLink(channel: channel, transport: session.transport)
        )
    }

    func forgetPhone(_ key: NoisePublicKey) {
        revocationGenerations[key, default: 0] += 1
    }
}

extension ManualTestClock {
    /// Only the end of a line sleeps now, because its last message left.
    func passTheLongestClose() async throws {
        try await waitUntilPendingSleepCount(atLeast: 1)
        advance(by: WordLineTiming.longestClose)
    }
}

private actor LineInbox {
    private var lines: [HostWordLine] = []

    func holdUntilTheEnd(_ open: HostWordLine) async {
        let heard = HeardMessages()
        lines.append(HostWordLine(peerPublicKey: open.peerPublicKey, line: WordLine(
            next: { await heard.next() },
            send: { await open.line.send($0) },
            close: { await open.line.close(saying: $0) }
        )))
        while let message = await open.line.next() {
            await heard.add(message)
        }
        await heard.end()
    }

    func next() async -> HostWordLine? {
        let end = ContinuousClock.now + .seconds(5)
        while lines.isEmpty, end > .now {
            guard await (try? Task.sleep(for: .milliseconds(2))) != nil else { return nil }
        }
        return lines.isEmpty ? nil : lines.removeFirst()
    }
}

private actor HeardMessages {
    private var messages: [PhoneWords] = []
    private var hasEnded = false

    func add(_ message: PhoneWords) {
        messages.append(message)
    }

    func end() {
        hasEnded = true
    }

    func next() async -> PhoneWords? {
        while messages.isEmpty, !hasEnded {
            guard await (try? Task.sleep(for: .milliseconds(2))) != nil else { return nil }
        }
        return messages.isEmpty ? nil : messages.removeFirst()
    }
}
