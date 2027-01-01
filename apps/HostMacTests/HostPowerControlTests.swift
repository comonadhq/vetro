import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Lock and Sleep Power Control Tests")
@MainActor
struct HostPowerControlTests {
    @Test("Allowed Session locks Mac and releases display hold only [control:host-lock-and-sleep]")
    func allowedSessionLocksAndReleasesDisplayHoldOnly() async throws {
        let assertionPort = RecordingPowerAssertionPort()
        let powerPort = StubHostPowerControlPort(lockSucceeds: true, lockReadsTrueAfterCalls: 1)
        let controller = try makeController(
            assertionPort: assertionPort,
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        let client = try await startPairedSession(on: controller)
        let sessionID = try #require(controller.activeSessionID)
        #expect(assertionPort.activeKinds() == [.systemIdleSleep, .displayIdleSleep])

        let requestID = UUID()
        let lockPayload = try ControlMessage.lockMac(requestID: requestID).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: lockPayload))

        let result = try await receivePowerActionResult(on: client)
        #expect(result == PowerActionResult(requestID: requestID, action: .lock, status: .done))
        #expect(powerPort.lockCallCount() == 1)
        #expect(powerPort.sleepCallCount() == 0)
        #expect(controller.sessionHold.hasSystemHold(for: sessionID))
        #expect(controller.sessionHold.hasDisplayHold(for: sessionID) == false)
        #expect(assertionPort.activeKinds() == [.systemIdleSleep])

        await client.close()
        await controller.stopHosting()
    }

    @Test("Allowed Session sleeps Mac, releases all holds, returns done, and ends Session with hostSleeping")
    func allowedSessionSleepsReleasesAllHoldsAndEndsWithSleepReason() async throws {
        let assertionPort = RecordingPowerAssertionPort()
        let powerPort = StubHostPowerControlPort(canSleep: true, sleepSucceeds: true)
        let controller = try makeController(
            assertionPort: assertionPort,
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        let client = try await startPairedSession(on: controller)
        #expect(assertionPort.activeKinds() == [.systemIdleSleep, .displayIdleSleep])

        let requestID = UUID()
        let sleepPayload = try ControlMessage.sleepMac(requestID: requestID).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: sleepPayload))

        var receivedResult: PowerActionResult?
        var receivedRevoke: RevokeSessionReason?
        for _ in 0 ..< 8 {
            do {
                let frame = try await client.receiveFrame()
                guard frame.channel == .control,
                      let message = try? ControlMessage.decode(frame.payload)
                else {
                    continue
                }
                switch message {
                case let .powerActionResult(result):
                    receivedResult = result
                case let .revokeSession(reason):
                    receivedRevoke = reason
                default:
                    break
                }
                if receivedResult != nil, receivedRevoke != nil {
                    break
                }
            } catch {
                break
            }
        }

        #expect(receivedResult == PowerActionResult(requestID: requestID, action: .sleep, status: .done))
        #expect(receivedRevoke == .hostSleeping)
        try await waitUntilMain { controller.activeSessionID == nil && powerPort.sleepCallCount() == 1 }
        #expect(controller.sessionHold.activeAssertionCount == 0)
        #expect(assertionPort.activeAssertions().isEmpty)

        await client.close()
        await controller.stopHosting()
    }

    @Test("Rejected macOS sleep returns failed and keeps active Session and hold")
    func rejectedMacOSSleepReturnsFailedAndKeepsSessionAndHoldActive() async throws {
        let assertionPort = RecordingPowerAssertionPort()
        let powerPort = StubHostPowerControlPort(canSleep: true, sleepSucceeds: false)
        let controller = try makeController(
            assertionPort: assertionPort,
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        let client = try await startPairedSession(on: controller)
        let sessionID = try #require(controller.activeSessionID)
        #expect(assertionPort.activeKinds() == [.systemIdleSleep, .displayIdleSleep])

        let requestID = UUID()
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.sleepMac(requestID: requestID).encode()
        ))

        let result = try await receivePowerActionResult(on: client)
        #expect(result == PowerActionResult(requestID: requestID, action: .sleep, status: .failed))
        #expect(powerPort.sleepCallCount() == 1)
        #expect(controller.activeSessionID == sessionID)
        #expect(assertionPort.activeKinds() == [.systemIdleSleep, .displayIdleSleep])

        await client.close()
        await controller.stopHosting()
    }

    @Test("Rejected sleep after Lock Mac restores only the system hold")
    func rejectedSleepAfterLockRestoresOnlySystemHold() async throws {
        let assertionPort = RecordingPowerAssertionPort()
        let powerPort = StubHostPowerControlPort(
            lockSucceeds: true,
            lockReadsTrueAfterCalls: 1,
            canSleep: true,
            sleepSucceeds: false
        )
        let controller = try makeController(
            assertionPort: assertionPort,
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        let client = try await startPairedSession(on: controller)
        let sessionID = try #require(controller.activeSessionID)

        let lockID = UUID()
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.lockMac(requestID: lockID).encode()
        ))
        #expect(
            try await receivePowerActionResult(on: client)
                == PowerActionResult(requestID: lockID, action: .lock, status: .done)
        )
        #expect(assertionPort.activeKinds() == [.systemIdleSleep])

        let sleepID = UUID()
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.sleepMac(requestID: sleepID).encode()
        ))
        #expect(
            try await receivePowerActionResult(on: client)
                == PowerActionResult(requestID: sleepID, action: .sleep, status: .failed)
        )
        #expect(controller.activeSessionID == sessionID)
        #expect(assertionPort.activeKinds() == [.systemIdleSleep])
        #expect(controller.sessionHold.hasSystemHold(for: sessionID))
        #expect(controller.sessionHold.hasDisplayHold(for: sessionID) == false)

        await client.close()
        await controller.stopHosting()
    }

    @Test("View-only and forced view-only refuse lock and sleep [control:power-view-only-refused]")
    func viewOnlyAndForcedViewOnlyRefusePowerActionsWithZeroPortCalls() async throws {
        let assertionPort = RecordingPowerAssertionPort()
        let powerPort = StubHostPowerControlPort(lockSucceeds: true, canSleep: true, sleepSucceeds: true)
        let controller = try makeController(
            assertionPort: assertionPort,
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        let client = try await startPairedSession(on: controller)

        await controller.setViewOnly(true)
        let lockID = UUID()
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.lockMac(requestID: lockID).encode()
        ))
        #expect(
            try await receivePowerActionResult(on: client)
                == PowerActionResult(requestID: lockID, action: .lock, status: .refusedViewOnly)
        )
        let sleepID = UUID()
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.sleepMac(requestID: sleepID).encode()
        ))
        #expect(
            try await receivePowerActionResult(on: client)
                == PowerActionResult(requestID: sleepID, action: .sleep, status: .refusedViewOnly)
        )
        #expect(powerPort.lockCallCount() == 0)
        #expect(powerPort.sleepCallCount() == 0)
        await client.close()
        await controller.stopHosting()

        let forcedPowerPort = StubHostPowerControlPort(lockSucceeds: true, canSleep: true, sleepSucceeds: true)
        let forcedController = try makeController(
            assertionPort: RecordingPowerAssertionPort(),
            powerPort: forcedPowerPort,
            accessibilityTrusted: false
        )
        let forcedClient = try await startPairedSession(on: forcedController)
        #expect(forcedController.isForcedViewOnly)

        let forcedLockID = UUID()
        try await forcedClient.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.lockMac(requestID: forcedLockID).encode())
        )
        #expect(
            try await receivePowerActionResult(on: forcedClient)
                == PowerActionResult(requestID: forcedLockID, action: .lock, status: .refusedViewOnly)
        )
        #expect(forcedPowerPort.lockCallCount() == 0)
        #expect(forcedPowerPort.sleepCallCount() == 0)
        await forcedClient.close()
        await forcedController.stopHosting()
    }

    @Test("Pre-handshake peer causes 0 power port calls")
    func preHandshakePeerCausesZeroPowerPortCalls() async throws {
        let preHelloPort = StubHostPowerControlPort(lockSucceeds: true, canSleep: true, sleepSucceeds: true)
        let preHelloController = try makeController(
            assertionPort: RecordingPowerAssertionPort(),
            powerPort: preHelloPort,
            accessibilityTrusted: true
        )
        try await preHelloController.startHosting(port: 0)
        let arbiter = try #require(preHelloController.sessionArbiter)
        await preHelloController.handleLockMac(requestID: UUID(), sessionID: UUID(), on: arbiter)
        await preHelloController.handleSleepMac(requestID: UUID(), sessionID: UUID(), on: arbiter)
        #expect(preHelloPort.lockCallCount() == 0)
        #expect(preHelloPort.sleepCallCount() == 0)
        await preHelloController.stopHosting()
    }

    @Test("Stop Hosting after sleep gate arms prevents calling macOS sleep")
    func stopHostingDuringSleepPreventsMacOSSleep() async throws {
        let assertionPort = RecordingPowerAssertionPort()
        let powerPort = StubHostPowerControlPort(canSleep: true, sleepSucceeds: true)
        let controller = try makeController(
            assertionPort: assertionPort,
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        let client = try await startPairedSession(on: controller)
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)
        let triggered = Mutex(false)
        let sawArmedGate = Mutex(false)
        assertionPort.setOnRelease {
            let shouldTrigger = triggered.withLock { already in
                if already {
                    return false
                }
                already = true
                return true
            }
            guard shouldTrigger else {
                return
            }
            MainActor.assumeIsolated {
                sawArmedGate.withLock { $0 = controller.power.callGate.isArmed(.session(sessionID)) }
                _ = controller.markHostingStopped()
            }
        }

        await controller.handleSleepMac(requestID: UUID(), sessionID: sessionID, on: arbiter)
        assertionPort.setOnRelease(nil)
        #expect(sawArmedGate.withLock { $0 } == true)
        #expect(controller.isHosting == false)
        #expect(powerPort.sleepCallCount() == 0)
        await controller.stopHosting()
        await client.close()
    }

    @Test("Disarmed sleep still restores prior holds and sends refusal even if view-only clears")
    func disarmedSleepRestoresPriorHoldsAndSendsRefusalAfterViewOnlyClears() async throws {
        let assertionPort = RecordingPowerAssertionPort()
        let powerPort = StubHostPowerControlPort(canSleep: true, sleepSucceeds: true)
        let controller = try makeController(
            assertionPort: assertionPort,
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        let client = try await startPairedSession(on: controller)
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)
        let triggered = Mutex(false)
        assertionPort.setOnRelease {
            let shouldTrigger = triggered.withLock { already in
                if already {
                    return false
                }
                already = true
                return true
            }
            guard shouldTrigger else { return }
            MainActor.assumeIsolated {
                controller.power.callGate.disarmAll()
            }
        }

        let requestID = UUID()
        await controller.handleSleepMac(requestID: requestID, sessionID: sessionID, on: arbiter)
        assertionPort.setOnRelease(nil)

        #expect(powerPort.sleepCallCount() == 0)
        #expect(assertionPort.activeKinds() == [.systemIdleSleep, .displayIdleSleep])
        let result = try await receivePowerActionResult(on: client)
        #expect(result == PowerActionResult(requestID: requestID, action: .sleep, status: .refusedViewOnly))
        await controller.stopHosting()
        await client.close()
    }
}

extension HostPowerControlTests {
    @Test("Enabling view-only disarms sleep gate before view-only state change is observed")
    func viewOnlyDisarmsSleepGateBeforeStateChangeNotification() async throws {
        let controller = try makeController(
            assertionPort: RecordingPowerAssertionPort(),
            powerPort: StubHostPowerControlPort(canSleep: true, sleepSucceeds: true),
            accessibilityTrusted: true
        )
        let client = try await startPairedSession(on: controller)
        let sessionID = try #require(controller.activeSessionID)
        controller.power.callGate.arm(.session(sessionID))

        var observedViewOnly = false
        var gateArmedWhileViewOnly = false
        controller.setSharingBadgeObserver { _, isViewOnly in
            guard isViewOnly else { return }
            observedViewOnly = true
            if controller.power.callGate.isArmed(.session(sessionID)) {
                gateArmedWhileViewOnly = true
            }
        }

        await controller.setViewOnly(true)
        #expect(observedViewOnly)
        #expect(gateArmedWhileViewOnly == false)
        await controller.stopHosting()
        await client.close()
    }
}

private extension HostPowerControlTests {
    func makeController(
        assertionPort: RecordingPowerAssertionPort,
        powerPort: StubHostPowerControlPort,
        accessibilityTrusted: Bool
    ) throws -> HostSessionController {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: accessibilityTrusted),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            powerServices: HostPowerServices(
                assertionPort: assertionPort,
                powerControlPort: powerPort,
                lockPollInterval: .milliseconds(1),
                lockPollAttempts: 5
            )
        )
    }

    func startPairedSession(on controller: HostSessionController) async throws -> ClientQuicTransport {
        try await controller.startHosting(port: 0)
        let listeningPort = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: listeningPort,
            hostPublicKey: hostPublicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        return client
    }

    func receivePowerActionResult(on client: ClientQuicTransport) async throws -> PowerActionResult {
        for _ in 0 ..< 8 {
            let frame = try await client.receiveFrame()
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload)
            else {
                continue
            }
            if case let .powerActionResult(result) = message {
                return result
            }
        }
        Issue.record("Timed out waiting for powerActionResult")
        return PowerActionResult(requestID: UUID(), action: .lock, status: .failed)
    }
}

final class StubHostPowerControlPort: HostPowerControlPort {
    private struct State {
        var lockCalls = 0
        var sleepCalls = 0
        var lockChecks = 0
        let lockSucceeds: Bool
        let lockReadsTrueAfterCalls: Int
        let canSleep: Bool
        let sleepSucceeds: Bool
    }

    private let state: Mutex<State>

    init(
        lockSucceeds: Bool = true,
        lockReadsTrueAfterCalls: Int = 1,
        canSleep: Bool = true,
        sleepSucceeds: Bool = true
    ) {
        state = Mutex(State(
            lockSucceeds: lockSucceeds,
            lockReadsTrueAfterCalls: lockReadsTrueAfterCalls,
            canSleep: canSleep,
            sleepSucceeds: sleepSucceeds
        ))
    }

    func lockScreen() -> Bool {
        state.withLock { current in
            current.lockCalls += 1
            return current.lockSucceeds
        }
    }

    func isScreenLocked() -> Bool {
        state.withLock { current in
            current.lockChecks += 1
            return current.lockCalls > 0 && current.lockChecks >= current.lockReadsTrueAfterCalls
        }
    }

    func canSleepSystem() -> Bool {
        state.withLock(\.canSleep)
    }

    func sleepSystem() -> Bool {
        state.withLock { current in
            current.sleepCalls += 1
            return current.sleepSucceeds
        }
    }

    func lockCallCount() -> Int {
        state.withLock(\.lockCalls)
    }

    func sleepCallCount() -> Int {
        state.withLock(\.sleepCalls)
    }
}
