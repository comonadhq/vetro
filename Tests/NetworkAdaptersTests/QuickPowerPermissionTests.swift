import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Permission of a quick action until its end", .loopbackNetwork, .timeLimit(.minutes(1)))
struct QuickPowerPermissionTests {
    @Test(
        "A phone that locks after a failed handshake opens no second connection [control:locked-phone-no-probe]",
        arguments: [true, false]
    )
    func lockedPhoneOpensNoProbe(staysUnlocked: Bool) async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
            ]),
            controlHeartbeatPolicy: .disabled,
            localProtocolFeatures: ProtocolFeatureSet.v1Baseline.subtracting(.shortNoisePowerAction)
        )
        let quicServer = HostQuicServer(arbiter: arbiter)
        let webSocketServer = HostDualWebSocketServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        let webSocketPort = try await webSocketServer.listen(port: 0)
        defer {
            Task {
                await quicServer.stop()
                await webSocketServer.stop()
            }
        }
        let expected: NetworkAdapterError = staysUnlocked
            ? .hostDoesNotSupportQuickPower
            : .powerActionCancelledByCaller

        let quicPhone = PhoneLock(staysUnlocked: staysUnlocked)
        await #expect(throws: expected) {
            _ = try await ClientQuicTransport(clientStaticKey: clientKey).sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostKey.publicKey,
                canSendPowerFrame: { quicPhone.isUnlocked() }
            )
        }
        let quicProbes = await arbiter.noiseHandshakeAttemptCount
        let webSocketPhone = PhoneLock(staysUnlocked: staysUnlocked)
        await #expect(throws: expected) {
            _ = try await ClientDualWebSocketTransport(clientStaticKey: clientKey).sendPowerAction(
                .lock,
                endpoint: DualWebSocketEndpoint(loopbackPort: webSocketPort),
                hostPublicKey: hostKey.publicKey,
                canSendPowerFrame: { webSocketPhone.isUnlocked() }
            )
        }

        #expect(quicProbes == (staysUnlocked ? 1 : 0))
        #expect(await arbiter.noiseHandshakeAttemptCount == (staysUnlocked ? 2 : 0))
    }

    @Test("A request that ends during the question about its permission sends nothing")
    func endDuringTheQuestionSendsNothing() async {
        let request = Task {
            try await requirePowerPermission {
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            }
        }

        await #expect(throws: NetworkAdapterError.powerActionCancelledByCaller) {
            try await request.value
        }
    }
}

private final class PhoneLock: Sendable {
    private let staysUnlocked: Bool
    private let questions = Mutex(0)

    init(staysUnlocked: Bool) {
        self.staysUnlocked = staysUnlocked
    }

    func isUnlocked() -> Bool {
        let isFirstQuestion = questions.withLock { count in
            count += 1
            return count == 1
        }
        return staysUnlocked || isFirstQuestion
    }
}
