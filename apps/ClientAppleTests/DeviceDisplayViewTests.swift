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
        .timeLimit(.minutes(1))
    )
    func phoneKeyboardKeepsTheShape() async throws {
        let phone = try await makePhone()
        phone.store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        try await TestWindowLease.withWindow(frame: scene.screen.bounds) { window in
            mount(phone.store, in: window)
            try await waitForClientCondition { phone.store.deviceDisplay.fit != nil }
            let fit = try #require(phone.store.deviceDisplay.fit)

            let keyboard = KeyboardWatch()
            phone.store.openMenuSearch()
            while !keyboard.isShown {
                try await Task.sleep(for: .milliseconds(10))
            }
            try await Task.sleep(for: .milliseconds(300))
            #expect(phone.store.deviceDisplay.fit == fit)
        }
        await phone.store.disconnect(reason: "test complete")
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

@MainActor
private final class KeyboardWatch {
    private(set) var isShown = false
    private var watch: Task<Void, Never>?

    init() {
        watch = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIResponder.keyboardDidShowNotification)
                .map({ _ in }) {
                self?.isShown = true
            }
        }
    }

    deinit {
        watch?.cancel()
    }
}
