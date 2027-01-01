import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

enum OwnQuestion: CaseIterable {
    case payment, notifications, camera, microphone, localNetwork

    @MainActor
    func ask(_ store: WorkspaceStore, _ isOpen: Bool) {
        switch self {
        case .payment:
            store.payment.isAtTheStore = isOpen
        case .notifications:
            store.alerts.isAsking = isOpen
        case .camera:
            store.firstScreen.isCameraQuestionDue = { isOpen }
            store.pairingEntry = PairingEntry()
        case .microphone:
            store.productivity.isMicrophoneQuestionOpen = isOpen
        case .localNetwork:
            guard isOpen else {
                store.nearby = NearbySearch()
                return
            }
            store.nearby.events = NearbyScript().events
            store.askForLocalNetwork()
            store.pairingEntry = PairingEntry()
        }
    }
}

@MainActor
private final class WaitingAlertReceiver: ApprovalAlertReceiving {
    let route = AlertRoute.ready
    private var waiter: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { waiter != nil }

    func turnOn(addresses _: [Data]) async -> AlertPermission {
        await withCheckedContinuation { waiter = $0 }
        return .allowed
    }

    func turnOff() async {}

    func finish() {
        waiter?.resume()
        waiter = nil
    }
}

@MainActor
@Suite("An interruption hides the Mac, and only a real absence locks Vetro", .timeLimit(.minutes(1)))
struct AppLockInterruptionTests {
    @Test(
        "An interruption of less than a minute does not lock Vetro [control:applock-interruption]",
        arguments: [
            (Duration.zero, false), (.milliseconds(59999), false), (.seconds(60), true), (.seconds(3600), true)
        ]
    )
    func shortInterruptionKeepsVetroOpen(time: Duration, locks: Bool) async {
        let clock = InterruptionClock()
        let lock = privacyLock(clock: clock)
        #expect(await lock.unlockSession())
        let generation = lock.lockGeneration

        lock.handleSceneWillDeactivateOrBackground()
        #expect(!lock.isLocked)
        clock.pass(time)
        lock.handleSceneDidBecomeActive()

        #expect(lock.isLocked == locks)
        #expect((lock.lockGeneration != generation) == locks)
    }

    @Test("Two short interruptions do not add up to a long one [control:applock-interruptions-apart]")
    func interruptionsDoNotAddUp() async {
        let clock = InterruptionClock()
        let lock = privacyLock(clock: clock)
        #expect(await lock.unlockSession())
        for _ in 0 ..< 3 {
            lock.handleSceneWillDeactivateOrBackground()
            clock.pass(.seconds(40))
            lock.handleSceneDidBecomeActive()
            clock.pass(.seconds(40))
        }
        #expect(!lock.isLocked)
    }

    @Test("A move to the background locks at once, also after an interruption [control:applock-background]")
    func backgroundLocksAtOnce() async {
        let lock = privacyLock()
        #expect(await lock.unlockSession())
        lock.handleSceneWillDeactivateOrBackground()
        lock.handleSceneWillDeactivateOrBackground(isBackground: true)
        #expect(lock.isLocked)
        lock.handleSceneDidBecomeActive()
        #expect(lock.isLocked)
    }

    @Test("The check starts by itself one time for each lock [control:applock-automatic]")
    func theCheckStartsByItselfOnce() async {
        let port = ScriptedCheckPort([.cancelled, .cancelled])
        let lock = privacyLock(port: port)
        #expect(lock.canUnlockByItself)
        #expect(await !lock.unlockSession(byItself: true))
        #expect(!lock.canUnlockByItself)
        #expect(await !lock.unlockSession(byItself: true))
        #expect(port.prompts == 1)
        #expect(await !lock.unlockSession())
        #expect(port.prompts == 2 && lock.isLocked)

        lock.handleSceneWillDeactivateOrBackground(isBackground: true)
        #expect(!lock.canUnlockByItself)
        lock.handleSceneDidBecomeActive()
        #expect(lock.canUnlockByItself)
        #expect(await lock.unlockSession(byItself: true))
        #expect(!lock.isLocked && port.prompts == 3)
    }

    @Test(
        "After iOS interrupts the check it starts one more time, never a third time [control:applock-automatic-again]"
    )
    func anInterruptedCheckStartsOnceMore() async {
        let port = ScriptedCheckPort(Array(repeating: .interrupted, count: 5))
        let lock = privacyLock(port: port)
        while lock.canUnlockByItself {
            #expect(await !lock.unlockSession(byItself: true))
        }
        #expect(port.prompts == 2 && lock.isLocked)
    }

    @Test(
        "A question that Vetro asked keeps the page sharp, also for more than a minute [control:applock-own-question]",
        arguments: OwnQuestion.allCases
    )
    func ownQuestionKeepsThePageSharp(question: OwnQuestion) async throws {
        let clock = InterruptionClock()
        let store = try await privacyStore(with: privacyLock(clock: clock))
        #expect(await store.unlockWithFaceID())
        try await withPrivacyWindow { window in
            question.ask(store, true)
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(!store.privacyCoverCoordinator.hasInstalledCover)
            clock.pass(.seconds(300))
            _ = store.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            #expect(!store.faceIDLockController.isLocked)

            question.ask(store, false)
            store.pairingEntry = nil
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
        }
    }

    @Test("After the answer about the network, the next interruption hides the Mac [control:applock-network-answered]")
    func answerAboutTheNetworkEndsTheQuestion() async throws {
        let clock = InterruptionClock()
        let store = try await privacyStore(with: privacyLock(clock: clock))
        #expect(await store.unlockWithFaceID())
        try await withPrivacyWindow { window in
            store.nearby.beat = .seconds(3600)
            OwnQuestion.localNetwork.ask(store, true)
            store.pairingEntry = nil
            _ = store.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(!store.privacyCoverCoordinator.hasInstalledCover)
            _ = store.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            #expect(store.nearby.access == .asking)

            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
            clock.pass(.seconds(61))
            _ = store.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            #expect(store.faceIDLockController.isLocked)
        }
    }

    @Test("A question that ends while Vetro is inactive gets the cover [control:applock-own-question-end]")
    func endOfAQuestionBringsTheCover() async throws {
        let store = try await privacyStore(with: privacyLock())
        #expect(await store.unlockWithFaceID())
        #expect(store.privacy.lookPause == .milliseconds(250))
        store.privacy.lookPause = .milliseconds(20)
        try await withPrivacyWindow { window in
            store.payment.isAtTheStore = true
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(!store.privacyCoverCoordinator.hasInstalledCover)
            store.payment.isAtTheStore = false
            try await waitForClientCondition(timeout: .seconds(3), label: "the cover") {
                store.privacyCoverCoordinator.hasInstalledCover
            }
        }
    }

    @Test(
        "In the background a question stops neither the cover nor the lock [control:applock-background-question]",
        arguments: OwnQuestion.allCases, [false, true]
    )
    func ownQuestionStopsNothingInTheBackground(question: OwnQuestion, hasAppLock: Bool) async throws {
        let store = try await privacyStore(with: privacyLock(isOn: hasAppLock))
        #expect(await store.unlockWithFaceID())
        try await withPrivacyWindow { window in
            question.ask(store, true)
            _ = store.applyScenePhaseChangeSynchronously(.background, targetWindows: [window])
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
            #expect(store.faceIDLockController.isLocked == hasAppLock)
        }
    }

    @Test("The payment sheet is a question only while it is open [control:applock-payment-question]")
    func paymentIsAQuestionOnlyWhileItIsOpen() async throws {
        let billing = CountingStoreKitClient()
        let store = try await privacyStore(with: privacyLock(), billing: billing)
        #expect(await store.unlockWithFaceID())
        try await withPrivacyWindow { window in
            billing.setDuringDialog { @MainActor in
                _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
                #expect(!store.privacyCoverCoordinator.hasInstalledCover)
                _ = store.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            }
            await store.purchasePersonal(.personalYearly)
            #expect(billing.callCount > 0)
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
        }
    }

    @Test("The silent check of the alerts is no question [control:applock-silent-alerts]")
    func silentAlertCheckGetsTheCover() async throws {
        let store = try await privacyStore(with: privacyLock())
        #expect(await store.unlockWithFaceID())
        let receiver = WaitingAlertReceiver()
        store.alerts.receiver = receiver
        try await withPrivacyWindow { window in
            let turnOn = Task { await store.setAlerts(true) }
            try await waitForClientCondition(label: "the check of the alerts") { receiver.isWaiting }
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
            receiver.finish()
            await turnOn.value
        }
    }

    @Test("The 60 seconds start when a question ends [control:applock-absence-after-question]", arguments: [
        (Duration.seconds(59), false), (.seconds(60), true)
    ])
    func absenceAfterAQuestionLocks(time: Duration, locks: Bool) async throws {
        let clock = InterruptionClock()
        let store = try await privacyStore(with: privacyLock(clock: clock))
        #expect(await store.unlockWithFaceID())
        store.macUnlockState.isAuthenticating = true
        await store.handleScenePhaseChange(.inactive)
        clock.pass(.seconds(300))
        store.macUnlockState.isAuthenticating = false
        store.endBiometricPrompt(ownerApproved: true)
        clock.pass(time)
        await store.handleScenePhaseChange(.active)
        #expect(store.faceIDLockController.isLocked == locks)
    }

    @Test("A match that waits for Vetro is good for less than a minute [control:applock-late-match]", arguments: [
        (Duration.seconds(300), Duration.seconds(59), false), (.seconds(1), .seconds(60), true)
    ])
    func matchWhileAwayGetsOld(beforeTheMatch: Duration, afterTheMatch: Duration, staysLocked: Bool) async {
        let clock = InterruptionClock()
        let port = GatedBiometricAuthPort()
        let lock = privacyLock(port: port, clock: clock)
        let unlock = Task { await lock.unlockSession(byItself: true) }
        await port.waitUntilPromptStarted()
        lock.handleSceneWillDeactivateOrBackground()
        clock.pass(beforeTheMatch)
        await port.resolvePrompt(with: .authenticated)
        #expect(await !unlock.value)
        clock.pass(afterTheMatch)
        #expect(lock.handleSceneDidBecomeActive() == !staysLocked)
        #expect(lock.isLocked == staysLocked)
    }

    @Test("A match for a new setting is good for one second while Vetro is away [control:privacy-change-old-match]")
    func matchForASettingGetsOld() async throws {
        let port = GatedBiometricAuthPort()
        let lock = privacyLock(port: port, isOn: false)
        lock.saveLockEnabled(true)
        #expect(lock.returnLimit == .seconds(1))
        lock.returnLimit = .milliseconds(60)
        let store = try await privacyStore(with: lock)
        store.privacy.lookPause = .milliseconds(20)
        let change = Task { await store.setPrivacy(PrivacyLevel.relaxed.choice) }
        await port.waitUntilPromptStarted()
        await store.handleScenePhaseChange(.inactive)
        await port.resolvePrompt(with: .authenticated)
        #expect(await !change.value)
        #expect(store.privacyChoice.level == .private)
        try await waitForClientCondition(timeout: .seconds(3), label: "the cover") {
            store.privacyCoverCoordinator.hasInstalledCover
        }
        await store.handleScenePhaseChange(.active)
    }

    @Test("A later choice wins over the check of an earlier one [control:privacy-change-order]")
    func laterChoiceWins() async throws {
        let port = GatedBiometricAuthPort()
        let lock = privacyLock(port: port, isOn: false)
        lock.saveLockEnabled(true)
        let store = try await privacyStore(with: lock)
        let lower = Task { await store.setPrivacy(PrivacyLevel.relaxed.choice) }
        await port.waitUntilPromptStarted()
        #expect(await store.setPrivacy(PrivacyLevel.strict.choice))
        await port.resolvePrompt(with: .authenticated)
        #expect(await !lower.value)
        #expect(store.privacyChoice.level == .strict)
    }

    @Test("A long interruption ends the visit and closes each page at once [control:applock-visit-end]")
    func longInterruptionEndsTheVisit() async throws {
        let clock = InterruptionClock()
        let sink = TrackingDisplaySink()
        let store = try await privacyStore(with: privacyLock(clock: clock), sink: sink)
        #expect(await store.unlockWithFaceID())
        #expect(store.hasTrustForThisVisit)
        try await withPrivacyWindow { window in
            let root = try #require(window.rootViewController)
            root.present(UIViewController(), animated: false)
            try await waitForClientCondition(label: "the page") { root.presentedViewController != nil }
            let flushes = sink.flushCount
            await store.handleScenePhaseChange(.inactive)
            clock.pass(.seconds(61))
            _ = store.applyScenePhaseChangeSynchronously(.active)
            #expect(store.faceIDLockController.isLocked)
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
            #expect(sink.flushCount > flushes)
            try await waitForClientCondition(timeout: .seconds(1), label: "the closed page") {
                root.presentedViewController == nil
            }
        }
        #expect(store.sessionBiometricTrust == SessionBiometricTrust())
    }

    @Test("A higher level needs no check until App Lock goes on, a lower one always does [control:privacy-change-asks]")
    func onlyALowerLevelOrAppLockAsks() async throws {
        let port = ScriptedCheckPort([.cancelled, .authenticated, .cancelled, .cancelled])
        let preferences = InMemoryClientPreferenceBackend()
        let lock = FaceIDLockController(authPort: port, preferences: preferences)
        let store = try await privacyStore(with: lock)
        var next = store.privacyChoice
        #expect(next.level == .relaxed)
        next.cover = .plain
        next.confirmsWindowButtons = true
        #expect(await store.setPrivacy(next))
        #expect(port.prompts == 0 && store.privacyChoice == next)

        #expect(await !store.setPrivacy(PrivacyLevel.strict.choice))
        #expect(port.prompts == 1 && store.privacyChoice == next)
        #expect(!preferences.bool(forKey: FaceIDLockController.preferenceKey))
        #expect(await store.setPrivacy(PrivacyLevel.strict.choice))
        #expect(port.prompts == 2 && store.privacyChoice.level == .strict)

        for lower in [PrivacyLevel.private, .relaxed] {
            #expect(await !store.setPrivacy(lower.choice))
            #expect(store.privacyChoice.level == .strict)
        }
        #expect(port.prompts == 4)
    }
}
