import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

extension FirstPracticeTests {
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
            store.noteToolUse(.touch)
            try await waitForClientCondition(label: "the hint") {
                store.touchAndToolbar.shownHints.contains(.touch)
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
}
