import SwiftUI
import Testing
import UIKit
@testable import VetroClient

private let moments: [(milliseconds: Int, isSearchOpening: Bool)] = [(0, true), (80, true), (300, true), (300, false)]

@Suite("A page that is not wanted any more while it opens", .timeLimit(.minutes(2)))
@MainActor
struct OpeningPageTests {
    @Test("App Lock closes a page that still opens [control:lock-closes-opening-page]", arguments: moments)
    func lockClosesAnOpeningPage(milliseconds: Int, isSearchOpening: Bool) async throws {
        try await withOpeningPage(for: milliseconds, isSearchOpening: isSearchOpening) { store, root in
            store.faceIDLockController.enableLock()
            _ = store.applyScenePhaseChangeSynchronously(.background)
            _ = store.applyScenePhaseChangeSynchronously(.active)
            #expect(store.faceIDLockController.shouldBlockVideoFrames)
            try await expectNoPage(over: root)
        }
    }

    @Test("A page closes while it still opens, and it opens again [control:opening-page-closes]", arguments: moments)
    func anOpeningPageCloses(milliseconds: Int, isSearchOpening: Bool) async throws {
        try await withOpeningPage(for: milliseconds, isSearchOpening: isSearchOpening) { store, root in
            store.openPage = nil
            try await expectNoPage(over: root)
            store.openPage = .settings
            try await waitForClientCondition(timeout: .seconds(5), label: "the page again") {
                root.presentedViewController?.isBeingPresented == false
            }
        }
    }

    private func expectNoPage(over root: UIViewController) async throws {
        try await Task.sleep(for: .milliseconds(1500))
        try await waitForClientCondition(timeout: .seconds(3), label: "no page over the first screen") {
            root.presentedViewController == nil
        }
    }

    private func withOpeningPage(
        for milliseconds: Int,
        isSearchOpening: Bool,
        _ body: @MainActor (WorkspaceStore, UIViewController) async throws -> Void
    ) async throws {
        let phone = try await SessionPhone.start()
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 1032, height: 1376)) { window in
            let screen = WorkspaceRootView(store: phone.store, isPadOverride: true, observesHardwareInput: false)
            let root = UIHostingController(rootView: screen)
            root.traitOverrides.horizontalSizeClass = .regular
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await phone.wait("the search") { searchField(in: window) != nil }
            if isSearchOpening {
                #expect(searchField(in: window)?.becomeFirstResponder() == true)
            }
            phone.store.openPage = .settings
            try await Task.sleep(for: .milliseconds(milliseconds))
            try await body(phone.store, root)
        }
        await phone.stop()
    }
}
