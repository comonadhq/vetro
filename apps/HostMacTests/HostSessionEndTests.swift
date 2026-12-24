import CoreProtocol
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

        switch stop {
        case .sleepOfTheMac: await sleep.macWillSleep()
        case .stopOfTheSharing: await harness.controller.turnSharingOff()
        case .quitOfTheApp, .restartForAnUpdate: await harness.controller.shutdownForTermination()
        }

        #expect(await receivedReason(on: harness) == stop.reason)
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
        let relay = SystemSleepRelay(limit: .seconds(5)) { _ in
            await Task.yield()
            log.withLock { $0.append("message") }
        }
        relay.setPermission { noticeID in log.withLock { $0.append("allow \(noticeID)") } }

        #expect(relay.receive(messageType: 0xE000_0270, noticeID: 5) == nil)
        let afterTheQuestion = log.withLock(\.self)
        await relay.receive(messageType: 0xE000_0280, noticeID: 7)?.value
        #expect(relay.receive(messageType: 0xE000_0300, noticeID: 9) == nil)

        #expect(afterTheQuestion == ["allow 5"])
        #expect(log.withLock(\.self) == ["allow 5", "message", "allow 7"])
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

final class ScriptedSystemSleep: HostSystemSleepObserving {
    private let handler = Mutex<BeforeSystemSleep?>(nil)

    var isObserved: Bool {
        handler.withLock { $0 != nil }
    }

    func startObserving(beforeSleep: @escaping BeforeSystemSleep) {
        handler.withLock { $0 = beforeSleep }
    }

    func stopObserving() {
        handler.withLock { $0 = nil }
    }

    func macWillSleep(deadline: ContinuousClock.Instant = .now + .seconds(2)) async {
        await handler.withLock(\.self)?(deadline)
    }
}
