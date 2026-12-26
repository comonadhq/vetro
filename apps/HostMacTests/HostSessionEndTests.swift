import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("The Phone Learns Why the Mac Ended the Session", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostSessionEndTests {
    enum Stop: String, CaseIterable, Sendable {
        case sleepOfTheMac
        case stopOfTheSharing
        case quitOfTheApp
        case restartForAnUpdate

        var reason: RevokeSessionReason {
            switch self {
            case .sleepOfTheMac: .hostSleeping
            case .stopOfTheSharing: .hostStopped
            case .quitOfTheApp: .hostQuit
            case .restartForAnUpdate: .hostUpdating
            }
        }
    }

    @Test(
        "Each end of the Mac side reaches the phone with its reason [control:host-end-reason]",
        arguments: Stop.allCases
    )
    func eachEndReachesThePhone(stop: Stop) async throws {
        let sleep = ScriptedSystemSleep()
        let updater = ScriptedRemoteUpdateDriver()
        updater.isRelaunchingForUpdate = stop == .restartForAnUpdate
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sleepObserver: sleep,
            updateDriver: updater
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }

        switch stop {
        case .sleepOfTheMac: await sleep.macWillSleep()
        case .stopOfTheSharing: await harness.controller.turnSharingOff()
        case .quitOfTheApp, .restartForAnUpdate: await harness.controller.shutdownForTermination()
        }

        let reason = await receivedReason(on: harness)
        #expect(reason == stop.reason)
        #expect(harness.controller.activeSessionID == nil)
        #expect(!harness.controller.isCaptureActive)
        #expect(harness.controller.isHosting == (stop == .sleepOfTheMac))
    }

    @Test("A phone that does not know the quit reason gets the older one [control:host-quit-older-phone]")
    func olderPhoneGetsTheOlderReason() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        try await harness.send(.hello(HelloPayload(
            deviceName: "Owner iPhone",
            supportsHEVC: true,
            features: .v1Baseline.subtracting(.quitReason)
        )))
        _ = try await harness.awaitNextSurfaceOutcome()

        await harness.controller.shutdownForTermination()

        #expect(await receivedReason(on: harness) == .hostStopped)
    }

    @Test("A stopped Host follows no sleep, and a new start follows it again [control:host-sleep-observer-life]")
    func observerLivesAsLongAsTheSharing() async throws {
        let sleep = ScriptedSystemSleep()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sleepObserver: sleep
        )
        defer { Task { await harness.stop() } }
        let whileSharing = sleep.isObserved

        await harness.controller.stopHosting()
        let afterStop = sleep.isObserved
        try await harness.controller.startHosting(port: 0)

        #expect([whileSharing, afterStop, sleep.isObserved] == [true, false, true])
    }

    @Test("A quit before the welcome gives the reason that each phone accepts [control:host-quit-before-welcome]")
    func quitBeforeTheWelcomeGivesTheOlderReason() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        await harness.captureSource.holdNextStart()
        try await harness.sendHello()
        await harness.captureSource.awaitHeldStart()

        await harness.controller.shutdownForTermination()
        await harness.captureSource.releaseHeldStart()

        #expect(await receivedReason(on: harness) == .hostStopped)
    }

    @Test("After Quit, no other phone puts the Mac to sleep [control:host-quit-power]")
    func quitClosesThePowerRequestsFirst() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }
        let isMacAsleep = Mutex(false)
        let quickSleep = ShortPowerActionRequest(
            requestID: UUID(),
            action: .sleep,
            peerPublicKey: harness.clientKey.publicKey,
            transportKind: .localNetwork,
            performIfAuthorized: { call in
                isMacAsleep.withLock { $0 = true }
                return call() == true ? .accepted : .rejected
            }
        )

        let quit = Task { @MainActor in await harness.controller.shutdownForTermination() }
        await Task.yield()
        let answer = await harness.controller.handleShortPowerAction(quickSleep)
        await quit.value
        let didAskTheMac = isMacAsleep.withLock { $0 }

        #expect(answer.status == .refusedNotReady)
        #expect(!didAskTheMac)
        #expect(await receivedReason(on: harness) == .hostQuit)
    }

    @Test("A phone that connects after the sleep notice gets the reason [control:host-sleep-new-session]")
    func newSessionAfterTheNoticeGetsTheReason() async throws {
        let sleep = ScriptedSystemSleep()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sleepObserver: sleep
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        await sleep.macWillSleep()

        #expect(try await firstAnswer(toANewPhoneOf: harness) == .revokeSession(reason: .hostSleeping))
        #expect(harness.controller.activeSessionID == nil)
    }

    @Test(
        "The Mac accepts Sessions again at the wake, and when no sleep follows [control:host-sleep-accepts-again]",
        arguments: [true, false]
    )
    func macAcceptsSessionsAgain(wakes: Bool) async throws {
        let sleep = ScriptedSystemSleep()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sleepObserver: sleep,
            sleepNoticeLife: wakes ? .seconds(30) : .milliseconds(50)
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        await sleep.macWillSleep()

        if wakes {
            await sleep.macWakes()
        }
        try await waitUntilMain { harness.controller.power.sleepNotice == nil }

        guard case .welcome = try await firstAnswer(toANewPhoneOf: harness) else {
            Issue.record("The Mac refused a Session")
            return
        }
        #expect(HostPowerServices().sleepNoticeLife == .seconds(30))
    }

    @Test("A Mac that slept accepts Sessions with no message of macOS [control:host-sleep-quiet-wake]", arguments: [
        (Duration.seconds(12), Duration.seconds(3), true),
        (.seconds(12), .seconds(12), false),
        (.milliseconds(3900), .seconds(3), false)
    ])
    func sleptMacAcceptsSessions(realTime: Duration, awakeTime: Duration, accepts: Bool) async throws {
        let sleep = ScriptedSystemSleep()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sleepObserver: sleep
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        await sleep.macWillSleep()
        harness.controller.power.sleepNotice = SleepNotice(
            atContinuousTime: .now - realTime,
            atAwakeTime: .now - awakeTime
        )

        let answer = try await firstAnswer(toANewPhoneOf: harness)

        #expect((answer == .revokeSession(reason: .hostSleeping)) == !accepts)
        #expect((harness.controller.activeSessionID != nil) == accepts)
    }

    @Test("A pairing that ends after the notice still shows as done [control:host-sleep-pairing]")
    func pairingAfterTheNoticeIsDone() async throws {
        let sleep = ScriptedSystemSleep()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sleepObserver: sleep
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        await harness.client.close()
        try await waitUntilMain { harness.controller.activeSessionID == nil }
        _ = try await harness.controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        await sleep.macWillSleep()

        await harness.controller.handleSessionEvent(.connected(AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: "peer-new",
            peerPublicKey: NoisePrivateKey().publicKey,
            shortAuthenticationString: "1234",
            wasNewlyPaired: true,
            sessionState: SessionStateMachine()
        )))

        #expect(harness.controller.hasPairedNewDevice)
        #expect(harness.controller.activePairingOffer == nil)
        #expect(harness.controller.activeSessionID == nil)
    }

    @Test("A Session that only the connection knows also gets the reason [control:host-sleep-held-session]")
    func heldSessionGetsTheReason() async throws {
        let sleep = ScriptedSystemSleep()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sleepObserver: sleep
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        harness.controller.activeSessionID = nil

        await sleep.macWillSleep()

        #expect(await receivedReason(on: harness) == .hostSleeping)
    }

    @Test("A sleep notice that comes too late ends no Session [control:host-sleep-late]")
    func lateNoticeEndsNoSession() async throws {
        let sleep = ScriptedSystemSleep()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sleepObserver: sleep
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        await sleep.macWillSleep(deadline: .now - .seconds(1))

        #expect(await receivedReason(on: harness) == nil)
        #expect(harness.controller.activeSessionID != nil)
    }

    @Test("The Mac sleeps only after the message, and an idle question waits for nothing [control:host-sleep-order]")
    func macSleepsAfterTheMessage() async {
        let log = Mutex<[String]>([])
        let relay = SystemSleepRelay(
            limit: .seconds(5),
            beforeSleep: { _ in
                await Task.yield()
                log.withLock { $0.append("message") }
            },
            afterWake: { log.withLock { $0.append("wake") } }
        )
        relay.setPermission { noticeID in log.withLock { $0.append("allow \(noticeID)") } }

        #expect(relay.receive(messageType: 0xE000_0270, noticeID: 5) == nil)
        let afterTheQuestion = log.withLock(\.self)
        await relay.receive(messageType: 0xE000_0280, noticeID: 7)?.value
        await relay.receive(messageType: 0xE000_0290, noticeID: 8)?.value
        await relay.receive(messageType: 0xE000_0300, noticeID: 9)?.value

        #expect(afterTheQuestion == ["allow 5"])
        #expect(log.withLock(\.self) == ["allow 5", "message", "allow 7", "wake", "wake"])
    }

    @Test("A Session end that hangs holds the sleep only for the limit [control:host-sleep-limit]")
    func hangingEndDoesNotHoldTheMac() async {
        let hanging = HostBoundedPauseGate()
        let isAllowed = Mutex(false)
        let relay = SystemSleepRelay(limit: .milliseconds(200)) { _ in await hanging.pauseOnce() }
        relay.setPermission { _ in isAllowed.withLock { $0 = true } }

        let took = await ContinuousClock().measure {
            await relay.receive(messageType: 0xE000_0280, noticeID: 7)?.value
        }
        hanging.release()

        #expect(isAllowed.withLock { $0 })
        #expect(took >= .milliseconds(200))
        #expect(took < .seconds(2))
        #expect(SystemSleepObserver.messageLimit == .seconds(2))
        #expect(HostPowerState(enableBonjour: true).sleepObserver is SystemSleepObserver)
    }

    private func firstAnswer(toANewPhoneOf harness: BiometricUnlockTestHarness) async throws -> ControlMessage? {
        let port = try #require(harness.controller.listeningPort)
        let phone = ClientQuicTransport(clientStaticKey: harness.clientKey)
        _ = try await phone.connect(host: "127.0.0.1", port: port, hostPublicKey: harness.hostPublicKey)
        let hello = HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)
        try? await phone.sendFrame(WireFrame(channel: .control, payload: ControlMessage.hello(hello).encode()))
        defer { Task { await phone.close() } }
        while let frame = try? await phone.receiveFrame() {
            let message = frame.channel == .control ? try ControlMessage.decode(frame.payload) : nil
            switch message {
            case .revokeSession, .welcome: return message
            default: continue
            }
        }
        return nil
    }

    private func receivedReason(on harness: BiometricUnlockTestHarness) async -> RevokeSessionReason? {
        try? await harness.send(.ping(timestampMs: 77))
        while let message = try? await harness.nextControlMessage() {
            switch message {
            case let .revokeSession(reason): return reason
            case .pong: return nil
            default: continue
            }
        }
        return nil
    }
}

extension HostSessionEndTests {
    @Test("End Session in Pair Device tells the phone why and frees the Mac [control:host-pair-end-session]")
    func endSessionFreesTheMac() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        #expect(harness.controller.busyPairingLine != nil)

        await harness.controller.endSessionToPair()

        #expect(await receivedReason(on: harness) == .sessionPreempted)
        try await waitUntilMain { harness.controller.activeSessionID == nil }
        let offer = try await harness.controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        #expect(harness.controller.activePairingOffer == offer)
    }
}

final class ScriptedSystemSleep: HostSystemSleepObserving {
    private let handler = Mutex<BeforeSystemSleep?>(nil)
    private let wakeHandler = Mutex<AfterSystemWake?>(nil)

    var isObserved: Bool {
        handler.withLock { $0 != nil }
    }

    func startObserving(beforeSleep: @escaping BeforeSystemSleep, afterWake: @escaping AfterSystemWake) {
        handler.withLock { $0 = beforeSleep }
        wakeHandler.withLock { $0 = afterWake }
    }

    func stopObserving() {
        handler.withLock { $0 = nil }
    }

    func macWillSleep(deadline: ContinuousClock.Instant = .now + .seconds(2)) async {
        await handler.withLock(\.self)?(deadline)
    }

    func macWakes() async {
        await wakeHandler.withLock(\.self)?()
    }
}
