import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Life of a pairing code")
struct PairingCodeLifeTests {
    struct ClockStep: Sendable {
        let wallSeconds: Int64
        let monotonicSeconds: Int64
        let isValid: Bool
    }

    @Test(
        "A pairing code lives 120 seconds on both clocks [control:pairing-code-both-clocks]",
        arguments: [
            ClockStep(wallSeconds: -3600, monotonicSeconds: 120, isValid: false),
            ClockStep(wallSeconds: 120, monotonicSeconds: 1, isValid: false),
            ClockStep(wallSeconds: -3600, monotonicSeconds: 119, isValid: true),
            ClockStep(wallSeconds: 119, monotonicSeconds: 119, isValid: true)
        ]
    )
    func codeLivesTheSameTimeOnBothClocks(_ step: ClockStep) async throws {
        let uptime = Mutex(ContinuousClock.now)
        let registry = PairingRegistry(monotonicNow: { uptime.withLock { $0 } })
        let used = await registry.issueTicket(mode: .qrCode, nowUnixSeconds: 10000)
        uptime.withLock { $0 += .seconds(step.monotonicSeconds) }
        let now = 10000 + step.wallSeconds

        #expect((registry.secondsLeft(of: used, nowUnixSeconds: now) > 0) == step.isValid)
        if step.isValid {
            #expect(try await registry.consume(ticketID: used.ticketID, nowUnixSeconds: now) == used)
        } else {
            await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
                _ = try await registry.consume(ticketID: used.ticketID, nowUnixSeconds: now)
            }
        }
    }

    @Test("A short code keeps its own life, and a purge removes it on the monotonic clock")
    func purgeUsesBothClocks() async {
        let uptime = Mutex(ContinuousClock.now)
        let registry = PairingRegistry(monotonicNow: { uptime.withLock { $0 } })
        let ticket = await registry.issueTicket(mode: .qrCode, nowUnixSeconds: 10000, ttlSeconds: 5)
        uptime.withLock { $0 += .seconds(5) }

        await registry.purgeExpired(nowUnixSeconds: 9000)

        await #expect(throws: NetworkAdapterError.pairingNotActive) {
            _ = try await registry.consume(ticketID: ticket.ticketID, nowUnixSeconds: 9000)
        }
    }

    @Test("A clock that goes back does not give the owner more time [control:approval-clock-step]", .loopbackNetwork)
    func clockStepDoesNotExtendTheQuestion() async throws {
        let hostKey = NoisePrivateKey()
        let wallSeconds = Mutex<Int64>(10000)
        let uptime = Mutex(ContinuousClock.now)
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            pairingRegistry: PairingRegistry(monotonicNow: { uptime.withLock { $0 } }),
            clock: { wallSeconds.withLock { $0 } },
            manualSASVerifier: { _ in
                try? await Task.sleep(for: .seconds(60))
                return false
            }
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }
        await server.setSessionEventHandler { event in
            if case .pairingStarted = event {
                wallSeconds.withLock { $0 -= 3600 }
                uptime.withLock { $0 += .seconds(119) }
            }
        }
        let ticket = await server.beginPairing(mode: .manualDetails)

        await #expect(throws: NetworkAdapterError.manualVerificationDenied) {
            _ = try await ClientQuicTransport().pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                approvalWait: PairingApprovalWait(seconds: 5, pingSeconds: 1),
                onProvisionalSAS: { _ in }
            )
        }
    }

    @Test(
        "Only the phone that knows the secret of a code uses it up [control:pairing-code-needs-proof]",
        .loopbackNetwork,
        arguments: [true, false]
    )
    func copiedTicketDoesNotSpendTheCode(isValidMessage: Bool) async throws {
        let hostKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: InMemoryPeerStore())
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }
        let ticket = await server.beginPairing(mode: .qrCode)
        let listenerID = UUID()
        await arbiter.registerListenerEpoch(1, for: listenerID)
        var attacker = try HandshakeState(
            pattern: .ikPSK2,
            role: .initiator,
            localStatic: NoisePrivateKey(),
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue,
            preSharedKey: .generate()
        )
        let message1 = try isValidMessage ? attacker.writeMessage() : Data(repeating: 0x41, count: 96)

        await #expect(throws: NetworkAdapterError.self) {
            _ = try await arbiter.authenticateClientMessage(
                .pairing(ticketID: ticket.ticketID, noiseMessage1: message1),
                routeContext: PeerRouteContext(
                    listenerID: listenerID,
                    acceptedEpoch: 1,
                    transportKind: .localNetwork,
                    remoteAddress: nil,
                    tailscalePeerIdentity: nil,
                    tailscaleLocalAPIGeneration: nil,
                    requiresQuickTunnelApproval: false
                ),
                on: UnusedPowerActionWireChannel()
            )
        }
        let phone = ClientQuicTransport()
        _ = try await phone.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey
        )

        #expect(await arbiter.activePeerPublicKey != nil)
        await phone.close()
    }
}
