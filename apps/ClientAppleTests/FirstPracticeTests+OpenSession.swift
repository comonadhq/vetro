import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

extension FirstPracticeTests {
    @Test("A hint that fades out does not use up the next one [control:tool-hint-fading]")
    func fadingHintKeepsItsWords() async throws {
        let defaults = try Defaults(hasEndedPractice: true)
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false))
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = WorkspaceRootView(store: store, observesHardwareInput: false)
            window.rootViewController = UIHostingController(rootView: root)
            window.makeKeyAndVisible()
            for tool in [ScreenTool.touch, .split] {
                store.selectScreenTool(tool)
                store.noteUse(of: .tool(tool))
                try await waitForClientCondition(label: "the hint") {
                    store.touchAndToolbar.shownHints.contains(.tool(tool))
                }
            }
            store.selectScreenTool(.split)
            store.productivity.menus.notice = "TextEdit did not run the command."
            store.selectScreenTool(.pointer)
            store.noteUse(of: .tool(.pointer))
            try await Task.sleep(for: .milliseconds(500))
            #expect(store.visibleGuideCard == .hint(.tool(.pointer)))
            #expect(!store.touchAndToolbar.shownHints.contains(.tool(.pointer)))
        }
        await store.disconnect(reason: "done")
    }

    @Test("A hint does not come back after a reconnect [control:tool-hint-reconnect]")
    func hintDoesNotComeBackAfterAReconnect() async throws {
        let defaults = try Defaults(hasEndedPractice: true)
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false))
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = WorkspaceRootView(store: store, observesHardwareInput: false)
            window.rootViewController = UIHostingController(rootView: root)
            window.makeKeyAndVisible()
            store.selectScreenTool(.touch)
            store.noteUse(of: .tool(.touch))
            try await waitForClientCondition(label: "the hint") {
                store.touchAndToolbar.shownHints.contains(.tool(.touch))
            }

            let connected = store.connectionState
            store.connectionState = .disconnected
            try await waitForClientCondition(label: "the end of the hint") {
                store.touchAndToolbar.waitingHint == nil
            }
            store.connectionState = connected

            #expect(store.visibleGuideCard == nil)
        }
        await store.disconnect(reason: "done")
    }

    @Test("A pairing ends the Session that opened under its page [control:client-pair-ends-session]")
    func pairingEndsAnOpenSession() async throws {
        let session = GatedOrderTransport(pauseFirstInput: false)
        let store = try await Self.connect(
            Defaults(hasEndedPractice: true).values,
            transport: session,
            pairing: GatedOrderTransport(pauseFirstInput: false)
        )

        _ = try await store.pairWithQRURI(
            FirstRunPairingTests.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI()
        )

        #expect(await session.closed)
        #expect(store.activeTransport == nil)
        #expect(store.connectionState == .disconnected)
    }

    @Test("A lock ends a hint also in the frame in which it shows [control:tool-hint-lock]")
    func lockEndsAHintAtOnce() async throws {
        let defaults = try Defaults(hasEndedPractice: true)
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false))
        let locks: [(ScreenTool, @MainActor (Bool) -> Void)] = [
            (.touch, { store.handleIncomingInputBlock($0 ? .screenLocked : nil) }),
            (.split, { isLocked in
                let state = HostLockStatePayload(
                    isScreenLocked: isLocked, isRemoteUnlockEnabled: false, isRemoteUnlockConfigured: false
                )
                store.handleIncomingHostLockState(state, token: store.activeSessionToken)
            })
        ]
        for (tool, setLocked) in locks {
            store.selectScreenTool(tool)
            store.noteUse(of: .tool(tool))
            #expect(store.visibleGuideCard == .hint(.tool(tool)))
            #expect(store.guideCardDidShow(.hint(.tool(tool))))
            setLocked(true)
            setLocked(false)
            #expect(store.visibleGuideCard == nil)
        }
        await store.disconnect(reason: "done")
    }
}
