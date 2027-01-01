import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Phone Keyboard on the Screen", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct PhoneKeyboardMountedTests {
    @Test("The open composition shows directly above the keys [control:phone-keyboard-composition-place]")
    func compositionShowsAboveTheKeys() async throws {
        try await withScreen(view: .split) { screen in
            screen.store.showComposition("nihongo")
            try await screen.wait("the composition above the keys") {
                $0.compositionFrame.maxY == $0.keyboardFrame.minY - CompositionPlace.gap
            }
            #expect(screen.frames.compositionFrame.minX == screen.frames.keyboardFrame.minX + 12)
        }
    }

    @Test("The Mac keys take the place of a phone keyboard that cannot open [control:phone-keyboard-fallback]")
    func macKeysTakeThePlace() async throws {
        try await withScreen(view: .split) { screen in
            let row = screen.frames.keyboardFrame
            screen.store.handleIncomingInputBlock(.passwordField)
            try await screen.wait("the Mac keys") { !$0.keyboardFrame.isEmpty && $0.keyboardFrame.minY != row.minY }
            #expect(screen.store.shownKeyboard == .mac)

            screen.store.handleIncomingInputBlock(nil)
            try await screen.wait("the phone keyboard") { $0.keyboardFrame == row }
            #expect(screen.store.shownKeyboard == .phone)

            screen.store.hardwareKeyboardChanged(isConnected: true)
            #expect(screen.store.shownKeyboard == nil)
        }
    }

    @Test(
        "A blocked Mac closes the phone keyboard, and it opens again after the block [control:blocked-panel-keyboard]",
        arguments: [InputBlockReason.viewOnly, .screenLocked]
    )
    func blockedMacClosesTheKeyboard(reason: InputBlockReason) async throws {
        try await withScreen(view: .split) { screen in
            let row = screen.frames.keyboardFrame
            screen.store.handleIncomingInputBlock(reason)
            try await screen.wait("the panel with no keys") { $0.panelFrame.height > 100 && $0.keyboardFrame.isEmpty }
            #expect(screen.store.shownKeyboard != .phone)

            screen.store.handleIncomingInputBlock(nil)
            try await screen.wait("the phone keyboard") { $0.keyboardFrame == row && $0.panelFrame.isEmpty }
        }
    }

    @Test(
        "A floating keyboard stays open and frees its place, and a hidden one closes [control:phone-keyboard-floating]",
        arguments: [true, false]
    )
    func floatingKeyboardStaysOpen(isFloating: Bool) async throws {
        try await withScreen(view: .split) { screen in
            try await waitForClientCondition(label: "the text input") {
                screen.store.phoneTyping.input?.isFirstResponder == true
            }
            let docked = screen.frames.keyboardFrame
            screen.store.phoneKeyboardHidden(isFloating: isFloating, isLandscape: false)
            #expect(screen.store.isPhoneKeyboardOpen == isFloating)
            if isFloating {
                try await screen.wait("the keys at the bottom") { $0.keyboardFrame.minY > docked.minY }
            }
        }
    }

    @Test("In Full, a banner starts at the top of the free area [control:phone-keyboard-banner-place]")
    func bannerStartsAtTheTop() async throws {
        try await withScreen(view: .full) { screen in
            let top = try #require(screen.window.rootViewController).view.safeAreaInsets.top
            screen.store.productivity.dictationState = .listening(volatileText: "Testing dictation")
            try await screen.wait("the banner") { !$0.statusBannerFrame.isEmpty }
            #expect(top > 20)
            #expect(screen.frames.statusBannerFrame.minY - screen.frames.videoFrame.minY < 20)
        }
    }

    @Test("An almost square window finds the height of its keyboard [control:phone-keyboard-square-window]")
    func squareWindowFindsTheHeight() async throws {
        try await withScreen(view: .full, size: CGSize(width: 830, height: 850)) { screen in
            let insets = try #require(screen.window.rootViewController).view.safeAreaInsets
            #expect(850 - insets.top - insets.bottom < 830)
            screen.store.phoneKeyboardCovers(300, isLandscape: false)
            screen.store.phoneKeyboardCovers(100, isLandscape: true)
            try await screen.wait("the keys") { $0.keyboardFrame.height == 346 }
        }
    }

    @MainActor
    final class Screen {
        let store: WorkspaceStore
        let window: UIWindow
        var frames = WorkspaceMeasuredFrames()

        init(store: WorkspaceStore, window: UIWindow) {
            self.store = store
            self.window = window
        }

        func view(at point: CGPoint) -> UIView? {
            let origin = window.rootViewController?.view.safeAreaInsets ?? .zero
            return window.hitTest(CGPoint(x: point.x + origin.left, y: point.y + origin.top), with: nil)
        }

        func wait(_ label: String, until isDone: (WorkspaceMeasuredFrames) -> Bool) async throws {
            try await waitForClientCondition(timeout: .seconds(5), label: label) {
                window.layoutIfNeeded()
                return isDone(frames)
            }
        }
    }

    func withScreen(
        view: ScreenView,
        keyboard: KeyboardKind = .phone,
        size: CGSize = CGSize(width: 402, height: 874),
        _ body: @MainActor (Screen) async throws -> Void
    ) async throws {
        let suite = "vetro.test.phone-keyboard-screen.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults).store
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: view, isKeyboardShown: true, keyboard: keyboard))
        store.phoneKeyboardCovers(335, isLandscape: false)
        store.phoneKeyboardCovers(210, isLandscape: true)
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: size)) { window in
            let screen = Screen(store: store, window: window)
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(
                store: store,
                isPadOverride: false,
                observesHardwareInput: false,
                onMeasuredFramesChange: { screen.frames = $0 }
            ))
            window.makeKeyAndVisible()
            try await screen.wait("the first layout") { !$0.toolButtonFrame.isEmpty && !$0.keyboardFrame.isEmpty }
            try await body(screen)
        }
        await store.disconnect(reason: "test complete")
    }
}
