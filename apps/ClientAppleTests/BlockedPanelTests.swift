import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

private let miss: LocalizedStringResource = "The unlock was not approved. Try again."

@MainActor
@Suite("The panel of a blocked Mac", .serialized, .timeLimit(.minutes(1)))
struct BlockedPanelTests {
    struct Words: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let reason: InputBlockReason
        var lockedMac = LockedMacStep.unlockHere
        var isUnlocking = false
        var problem: LocalizedStringResource?
        let words: String
        var step = BlockedPanel.Step.onTheMac
    }

    @Test("The panel names the state and its one next step [control:blocked-panel-texts]", arguments: [
        Words(testDescription: "ready", reason: .screenLocked, words: "Studio Mac is locked.", step: .unlock),
        Words(
            testDescription: "after a miss",
            reason: .screenLocked,
            problem: miss,
            words: "Studio Mac is still locked. The unlock was not approved. Try again.",
            step: .unlock
        ),
        Words(
            testDescription: "during the unlock",
            reason: .screenLocked,
            isUnlocking: true,
            problem: miss,
            words: "Unlocking Mac...",
            step: .unlocking
        ),
        Words(
            testDescription: "the setting is off",
            reason: .screenLocked,
            lockedMac: .turnOnRemoteUnlock,
            words: """
            Studio Mac is locked. Your iPhone cannot unlock it yet. Next time you are at the Mac, open Vetro there \
            and turn on Unlock With iPhone.
            """
        ),
        Words(
            testDescription: "no saved password",
            reason: .screenLocked,
            lockedMac: .finishRemoteUnlock,
            words: """
            Studio Mac is locked. Your iPhone cannot unlock it now. Next time you are at the Mac, open Vetro there \
            and set up Unlock With iPhone again.
            """
        ),
        Words(
            testDescription: "iPad",
            reason: .screenLocked,
            lockedMac: .needsIPhone,
            words: "Studio Mac is locked. To unlock it with Vetro, use an iPhone."
        ),
        Words(
            testDescription: "an older Mac app",
            reason: .screenLocked,
            lockedMac: .unlockAtTheMac,
            words: "Studio Mac is locked. Unlock it on the Mac to continue."
        ),
        Words(
            testDescription: "View-Only",
            reason: .viewOnly,
            words: "You can only watch. View-Only is on. Turn it off in Vetro on the Mac."
        ),
        Words(
            testDescription: "stopped",
            reason: .sharingStopped,
            words: "Someone stopped sharing on the Mac.",
            step: .chooseDisplay
        ),
        Words(
            testDescription: "no Screen Recording",
            reason: .screenRecordingMissing,
            words: "The Mac does not let Vetro see the screen. Open Vetro on the Mac and allow Screen Recording."
        ),
        Words(
            testDescription: "no control",
            reason: .accessibilityMissing,
            words: """
            The Mac does not let Vetro control all apps. Open Vetro on the Mac and allow control of all apps.
            """
        )
    ])
    func panelNamesTheStep(row: Words) {
        let panel = BlockedPanel.of(
            row.reason,
            macName: "Studio Mac",
            lockedMac: row.lockedMac,
            isUnlocking: row.isUnlocking,
            problem: row.problem
        )
        #expect(panel.words == row.words)
        #expect(panel.step == row.step)
    }

    @Test("Only a Mac that this phone can unlock has the button Unlock [control:blocked-panel-unlock]")
    func onlyAReadyMacHasUnlock() {
        for reason in InputBlockReason.allCases {
            for lockedMac in LockedMacStep.allCases {
                for problem in [nil, miss] {
                    let panel = BlockedPanel.of(reason, macName: "Mac", lockedMac: lockedMac, problem: problem)
                    let canUnlock = reason == .screenLocked && lockedMac == .unlockHere
                    #expect((panel.step == .unlock) == canUnlock, "\(reason) \(lockedMac)")
                    #expect(!String(localized: panel.title).isEmpty && panel.reason == reason)
                }
            }
        }
    }

    @Test("The panel stays until the block ends, and no message covers its words [control:blocked-panel-stays]")
    func panelStaysUntilTheEnd() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        let place = MessagePlace.workspace(isCovered: false, showsGuide: true)
        for reason in [InputBlockReason.screenLocked, .viewOnly, .sharingStopped, .screenRecordingMissing] {
            store.handleIncomingInputBlock(reason)
            store.showInputBlockNotice()
            store.endMessages(store.messagesThatEnd(in: place))
            #expect(store.blockedPanel?.reason == reason)
            #expect(store.messages(in: place).isEmpty, "\(reason)")
            store.handleIncomingInputBlock(nil)
            #expect(store.blockedPanel == nil)
        }
        await store.disconnect(reason: "test complete")
        #expect(store.blockedPanel == nil)
    }

    @Test("After an unlock, a late report shows no panel [control:blocked-panel-old-news]")
    func lateReportShowsNoPanel() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        store.handleIncomingInputBlock(.screenLocked)
        #expect(store.blockedPanel?.reason == .screenLocked)
        store.handleIncomingHostLockState(
            HostLockStatePayload(isScreenLocked: false, isRemoteUnlockEnabled: true, isRemoteUnlockConfigured: true),
            token: store.activeSessionToken
        )
        #expect(store.inputBlockReason == .screenLocked)
        #expect(store.blockedPanel == nil && store.shownKinds.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("While the Mac asks its owner, the phone does not say View-Only [control:blocked-panel-mac-asks]")
    func askingMacIsNotViewOnly() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        store.biometricReconfirmState.isWaitingForMac = true
        store.handleIncomingInputBlock(.viewOnly)
        #expect(store.blockedPanel == nil)
        #expect(store.shownKinds == [.biometricReconfirm])
        store.biometricReconfirmState.isWaitingForMac = false
        #expect(store.blockedPanel?.reason == .viewOnly)
        await store.disconnect(reason: "test complete")
    }

    @Test("A new password field starts its own rest after a panel [control:blocked-panel-new-field]")
    func newFieldStartsItsRest() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        store.handleIncomingInputBlock(.viewOnly)
        store.showInputBlockNotice()
        store.screenState.fieldLeave.rest = TapRest()
        store.handleIncomingInputBlock(.passwordField)
        #expect(!store.screenState.fieldLeave.rest.isOver())
        #expect(store.shownKinds == [.passwordField])
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "A touch in the place of the panel sends nothing right after the block [control:blocked-panel-rest]",
        arguments: ScreenView.allCases
    )
    func touchAfterTheBlockIsNoInput(view: ScreenView) async throws {
        let store = ApprovalFixture.makeConnectedStore(showsPictureOnly: view == .full)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            var frames = WorkspaceMeasuredFrames()
            let host = UIHostingController(rootView: WorkspaceRootView(
                store: store,
                foldObservationOverride: .unavailable,
                observesHardwareInput: false,
                onMeasuredFramesChange: { frames = $0 }
            ).environment(\.touchRestTime, .seconds(5)))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the picture") { frames.videoFrame.height > 100 }
            #expect(frames.panelFrame.isEmpty)

            store.handleIncomingInputBlock(.viewOnly)
            try await waitForClientCondition(label: "the panel") { frames.panelFrame.height > 60 }
            let place = CGPoint(x: frames.panelFrame.midX, y: frames.panelFrame.midY)
            #expect(!Self.reachesTheMac(place, in: window))

            store.handleIncomingInputBlock(nil)
            try await waitForClientCondition(label: "no panel") { frames.panelFrame.isEmpty }
            #expect(!Self.reachesTheMac(place, in: window))
            try await waitForClientCondition(label: "the input") { Self.reachesTheMac(place, in: window) }
        }
    }

    @Test(
        "The open controls name the reason and the next step [control:controls-block-reason]",
        arguments: [DynamicTypeSize.large, .accessibility5]
    )
    func controlsNameTheReason(size: DynamicTypeSize) async throws {
        let store = ApprovalFixture.makeConnectedStore()
        let fan = ToolFanView(
            setup: ScreenSetup(model: .pointer, view: .split, isKeyboardShown: false),
            isOverPicture: false,
            facts: FunctionFacts(isConnected: true),
            blocked: store.blockNotice(for: .viewOnly),
            macLine: "Studio Mac",
            listFrame: CGRect(x: -330, y: -760, width: 350, height: 720),
            isOpen: .constant(true),
            onSelect: { _ in },
            onEnd: {}
        )
        .position(x: 360, y: 820)
        .ignoresSafeArea()
        .environment(\.dynamicTypeSize, size)

        let lines = try await recognizeRenderedLines(in: fan, size: CGSize(width: 402, height: 874), style: .light)
        let text = lines.map(\.text).joined(separator: " ")
        for part in ["View-Only", "Turn it off", "End Session"] {
            #expect(text.contains(part), "\(part): \(text)")
        }
    }

    private static func reachesTheMac(_ place: CGPoint, in window: UIWindow) -> Bool {
        sequence(first: window.hitTest(place, with: nil), next: { $0?.superview }).prefix { $0 != nil }.contains {
            $0 is IndirectPointerCaptureUIView || $0 is TrackpadControlUIView || $0 is KeyboardTouchUIView
        }
    }
}
