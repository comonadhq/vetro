import CoreProtocol
import CryptoNoise
import Foundation

public struct HostWordLine: Sendable {
    public let peerPublicKey: NoisePublicKey
    public let line: WordLine<MacEar, PhoneWords>

    public init(peerPublicKey: NoisePublicKey, line: WordLine<MacEar, PhoneWords>) {
        self.peerPublicKey = peerPublicKey
        self.line = line
    }
}

struct HostWordLines {
    struct Open {
        let id: UUID
        let peerPublicKey: NoisePublicKey
        let route: PeerRouteContext
        let link: WordLineLink<MacEar, PhoneWords>
        var unprovenTailnetChecksInARow = 0
    }

    var handler: HostSessionArbiter.WordLineHandler?
    var timing = WordLineTiming()
    var open: Open?
}

public extension HostSessionArbiter {
    typealias WordLineHandler = @Sendable (HostWordLine) async -> Void

    /// With no handler, the Host refuses a Word Line as an older Mac does.
    func setWordLineHandler(_ handler: WordLineHandler?, timing: WordLineTiming = WordLineTiming()) {
        wordLines.handler = handler
        wordLines.timing = timing
    }
}

extension HostSessionArbiter {
    func authenticateWordLinePeer(
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) -> UUID {
        guard wordLines.handler != nil, !routeContext.transportKind.isCloudflareTunnel else {
            throw .invalidHandshakeHeader
        }
        var exchange = try await openShortExchange(
            .words,
            noiseMessage1: noiseMessage1,
            routeContext: routeContext,
            on: channel
        )
        guard wordLines.open.map({ $0.peerPublicKey == exchange.remoteKey }) ?? true else {
            await sendAuthenticatedFinalRejection(.hostBusy, transport: &exchange.transport, on: channel)
            throw .hostBusy
        }
        let ready = try encodeServerHandshakeReady(tag: ShortRequestMode.words.readyTag, transport: &exchange.transport)
        let (remoteKey, generation) = (exchange.remoteKey, exchange.revocationGeneration)
        let link = WordLineLink<MacEar, PhoneWords>(
            channel: channel,
            transport: exchange.transport,
            timing: wordLines.timing,
            isAllowed: { [weak self] in
                await self?.isPeerStillAllowed(remoteKey, since: generation, routeContext: routeContext) == true
            }
        )
        let opened = HostWordLines.Open(id: UUID(), peerPublicKey: remoteKey, route: routeContext, link: link)
        let older = wordLines.open
        wordLines.open = opened
        await older?.link.abort()
        if let session = activeConnection, session.peerPublicKey == remoteKey {
            await terminateSession(session.id, cause: .connectionClosed)
        }
        do throws(NetworkAdapterError) {
            try await sendReady(ready, on: channel)
        } catch {
            await endWordLine { $0.id == opened.id }
            throw error
        }
        return opened.id
    }

    func runWordLine(_ id: UUID) async {
        guard let open = wordLines.open, open.id == id, let handler = wordLines.handler else {
            return
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await open.link.run() }
            group.addTask {
                await handler(HostWordLine(peerPublicKey: open.peerPublicKey, line: open.link.line))
                await open.link.close(saying: nil)
            }
            await group.waitForAll()
        }
        if wordLines.open?.id == id {
            wordLines.open = nil
        }
    }

    func endWordLine(where shouldEnd: (HostWordLines.Open) -> Bool) async {
        guard let open = wordLines.open, shouldEnd(open) else {
            return
        }
        wordLines.open = nil
        await open.link.abort()
    }

    func recheckTailnetPeerOfWordLine() async {
        guard let open = wordLines.open, open.route.transportKind == .tailscaleDirect else {
            return
        }
        guard let verifier = tailnetPeerVerifier, let address = open.route.remoteAddress else {
            return await endWordLine { $0.id == open.id }
        }
        let lookup = await lookUpTailnetPeerAgain(verifier: verifier, remoteAddress: address)
        switch tailnetPeerVerdict(lookup) {
        case .allowed:
            changeWordLine(open.id) { $0.unprovenTailnetChecksInARow = 0 }
        case .denied:
            await endWordLine { $0.id == open.id }
        case .unproven:
            changeWordLine(open.id) { $0.unprovenTailnetChecksInARow += 1 }
            await endWordLine {
                $0.id == open.id && $0.unprovenTailnetChecksInARow >= unprovenTailnetChecksThatEndASession
            }
        }
    }

    private func changeWordLine(_ id: UUID, _ change: (inout HostWordLines.Open) -> Void) {
        guard var open = wordLines.open, open.id == id else {
            return
        }
        change(&open)
        wordLines.open = open
    }

    private func isPeerStillAllowed(
        _ remoteKey: NoisePublicKey,
        since generation: UInt64,
        routeContext: PeerRouteContext
    ) -> Bool {
        (try? ensurePeerStillAllowed(remoteKey, since: generation, routeContext: routeContext)) != nil
    }
}
