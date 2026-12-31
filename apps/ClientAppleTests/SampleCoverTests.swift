import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("The sample Mac behind the cover and behind App Lock", .serialized, .timeLimit(.minutes(1)))
struct SampleCoverTests {
    @Test("With no Mac and no App Lock, an inactive moment covers an open sample [control:sample-cover]")
    func inactiveMomentCoversTheSample() async throws {
        let (live, visit) = try await SampleVisitTests.open()
        try await withPrivacyWindow { window in
            _ = live.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(live.privacyCoverCoordinator.hasInstalledCover)
            #expect(!visit.store.isSceneActive)
            #expect(!visit.store.privacyCoverCoordinator.hasInstalledCover)
            _ = live.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            #expect(!live.privacyCoverCoordinator.hasInstalledCover)
            #expect(visit.store.canUseOnScreenKeys)

            live.endSample()
            _ = live.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(!live.privacyCoverCoordinator.hasInstalledCover)
        }
    }

    @Test("A drawing that is ready while Vetro is hidden waits for the return [control:sample-cover-picture]")
    func hiddenDrawingWaits() async throws {
        let (live, visit) = try await SampleVisitTests.open()
        let store = visit.store
        try await withPrivacyWindow { window in
            store.tapOnScreenKey(scancode: 0x00)
            await Task.yield()
            _ = live.applyScenePhaseChangeSynchronously(.background, targetWindows: [window])
            #expect(store.videoRenderer.presentedSurfaceRevision == nil)
            try await Task.sleep(for: .milliseconds(400))
            #expect(store.videoRenderer.presentedSurfaceRevision == nil)
            _ = live.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            try await waitForClientCondition(label: "a new picture") {
                store.videoRenderer.presentedSurfaceRevision == 1
            }
            try await waitForClientCondition(label: "no cover") { !live.privacyCoverCoordinator.hasInstalledCover }
        }
    }

    @Test("The microphone question of the sample keeps it sharp, and Allow then listens [control:sample-microphone]")
    func microphoneQuestionKeepsTheSample() async throws {
        let (clock, dictation) = (InterruptionClock(), FakeDictationBackend())
        let lock = privacyLock(clock: clock)
        #expect(await lock.unlockSession())
        let live = makeSampleClient(lock: lock, dictation: dictation)
        live.openSample(renderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()))
        let store = try #require(live.firstScreen.sample).store
        try await waitForClientCondition(label: "the picture") { store.readyInputSurfaceRevision == 1 }
        dictation.holdMicrophoneQuestion()
        try await withPrivacyWindow { window in
            let start = Task { await store.toggleDictation() }
            try await waitForClientCondition(label: "the question") { dictation.isMicrophoneQuestionShown }
            _ = live.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(!live.privacyCoverCoordinator.hasInstalledCover)
            clock.pass(.seconds(61))
            dictation.answerMicrophoneQuestion(.granted)
            _ = live.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            #expect(!lock.isLocked)
            await start.value
            #expect(store.dictationState.isActive)
        }
        live.endSample()
        #expect(!store.dictationState.isActive)
    }

    @Test("App Lock takes the sample away and gives it back with its text [control:sample-lock]")
    func lockKeepsTheText() async throws {
        let lock = privacyLock(port: ScriptedCheckPort())
        #expect(await lock.unlockSession())
        let live = makeSampleClient(lock: lock)
        live.openSample(renderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()))
        let visit = try #require(live.firstScreen.sample)
        let store = visit.store
        try await waitForClientCondition(label: "the picture") { store.readyInputSurfaceRevision == 1 }
        store.tapOnScreenKey(scancode: 0x00)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: live))
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            store.openPage = .ownMac
            try await waitForClientCondition(label: "the open page") { store.isModalPresented }
            _ = live.applyScenePhaseChangeSynchronously(.background, targetWindows: [window])
            #expect(lock.isLocked)
            #expect(store.openPage == nil)
            _ = live.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            #expect(!store.isSceneActive)
            #expect(store.videoRenderer.presentedSurfaceRevision == nil)

            #expect(await live.unlockWithFaceID())
            #expect(store.isSceneActive)
            await live.waitForPicture()
            #expect(store.readyInputSurfaceRevision == 1)
            #expect(visit.mac.desktop.typed == "a")
            #expect(live.firstScreen.sample === visit)
            try await waitForClientCondition(label: "the input after the match") { store.canUseOnScreenKeys }
            store.tapOnScreenKey(scancode: 0x00)
            #expect(visit.mac.desktop.typed == "aa")
        }
    }

    @Test("An open page of Vetro ends the sample below it [control:sample-page-ends-it]")
    func openPageEndsTheSample() async throws {
        let (live, _) = try await SampleVisitTests.open()
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: live))
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            #expect(live.firstScreen.sample != nil)
            live.pairingEntry = PairingEntry()
            try await waitForClientCondition(label: "the end of the sample") { live.firstScreen.sample == nil }
            live.pairingEntry = nil
        }
    }
}
