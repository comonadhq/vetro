import Combine
import CoreGraphics
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("The workspace reports its shape for the Mac display")
@MainActor
struct DeviceDisplayViewTests {
    @Test("A new window size sends one request, also after the background [control:device-display-view]")
    func newWindowSizeSendsOneRequest() async throws {
        let phone = try await makePhone()
        let (store, transport) = (phone.store, phone.transport)
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 900, height: 600)) { window in
            mount(store, in: window)
            try await waitForClientCondition { store.deviceDisplay.fit != nil }
            await store.setVetroDisplay(isOn: true)
            try await answer(on: phone, revision: 2)

            window.frame.size = CGSize(width: 700, height: 600)
            window.layoutIfNeeded()
            try await waitForClientCondition { await transport.displayRequests.count == 2 }
            try await answer(on: phone, revision: 3)

            store.isSceneActive = false
            window.frame.size = CGSize(width: 600, height: 700)
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            #expect(await transport.displayRequests.count == 2)

            store.isSceneActive = true
            try await waitForClientCondition { await transport.displayRequests.count == 3 }
        }
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "The keyboard of the phone does not change the Mac display [control:device-display-ios-keyboard]",
        .timeLimit(.minutes(1)),
        arguments: IOSKeyboard.allCases
    )
    func phoneKeyboardKeepsTheShape(keyboard: IOSKeyboard) async throws {
        let phone = try await makePhone()
        let store = phone.store
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        try await TestWindowLease.withWindow(frame: scene.screen.bounds) { window in
            mount(store, in: window)
            try await waitForClientCondition { store.deviceDisplay.fit != nil }
            if keyboard != .keys {
                let split = store.deviceDisplay.fit
                store.hardwareChanged(hasInput: true, hasKeyboard: true, isPad: false)
                try await waitForClientCondition(label: "the size of Full") { store.deviceDisplay.fit != split }
            }
            let fit = try #require(store.deviceDisplay.fit)

            try await show(keyboard, over: window, store: store)
            #expect(store.deviceDisplay.fit == fit)
        }
        await store.disconnect(reason: "test complete")
    }

    enum IOSKeyboard: CaseIterable {
        case keys, barOfAHardwareKeyboard, nothingWithAHardwareKeyboard

        var height: CGFloat {
            switch self {
            case .keys: 336
            case .barOfAHardwareKeyboard: 55
            case .nothingWithAHardwareKeyboard: 0
            }
        }
    }

    private func show(_ keyboard: IOSKeyboard, over window: UIWindow, store: WorkspaceStore) async throws {
        let keys = UIView(frame: CGRect(x: 0, y: 0, width: window.bounds.width, height: keyboard.height))
        let editing = NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)
            .compactMap { $0.object as? UITextField }
            .first { $0.window === window }
            .sink { $0.inputView = keys }
        defer { editing.cancel() }
        var top: CGFloat?
        let watch = NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
            .compactMap { ($0.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY }
            .sink { top = $0 }
        defer { watch.cancel() }
        store.openMenuSearch()
        let search = try await focusedSearch(over: window)
        try await waitForClientCondition(label: "the test keyboard") {
            keyboard.height == 0 || (keys.window != nil && top == window.bounds.maxY - keyboard.height)
        }
        try await Task.sleep(for: .milliseconds(400))
        #expect(search.inputView === keys)
        #expect(search.isFirstResponder)
    }

    private func focusedSearch(over window: UIWindow) async throws -> UITextField {
        while true {
            if let page = window.rootViewController?.presentedViewController, page.transitionCoordinator == nil,
               let search = FoldablePoseLayoutTests.firstSubview(ofType: UITextField.self, in: page.view),
               search.isFirstResponder {
                return search
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makePhone() async throws -> DisplayFocusClientFixture {
        try await makeDisplayFocusClientFixture(
            productivityConfig: ClientProductivityConfiguration(displaySettleTime: .milliseconds(30))
        )
    }

    private func mount(_ store: WorkspaceStore, in window: UIWindow) {
        window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: store))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
    }

    private func answer(on phone: DisplayFocusClientFixture, revision: UInt64) async throws {
        let request = try #require(phone.store.displayFocusState.pendingRequestID)
        let info = try makeDisplayInfo(id: 77, isVirtual: true, aspect: .viewport, width: 900, height: 600)
        try await phone.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: info, surfaceRevision: revision, requestID: request
        ))
        try await waitForClientCondition { phone.store.displayFocusState.pendingRequestID == nil }
    }
}
