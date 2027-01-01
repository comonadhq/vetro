import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Messages on the Session Screen", .serialized, .timeLimit(.minutes(1)))
struct SessionMessageTests {
    enum LongMessage: CaseIterable {
        case passwordField
        case unknownDisplay
    }

    nonisolated static let screens = [
        CGSize(width: 375, height: 667), CGSize(width: 375, height: 812), CGSize(width: 400, height: 834)
    ]

    @Test(
        "At the largest text, a message scrolls and leaves the V button free [control:banner-largest-text]",
        arguments: FullRun.isOn ? screens : Array(screens.prefix(1)),
        FullRun.isOn ? LongMessage.allCases : [.passwordField]
    )
    func largestTextLeavesTheButtonFree(size: CGSize, message: LongMessage) async throws {
        for view in ScreenView.allCases {
            let store = try await connectedStore(view: view)
            switch message {
            case .passwordField: store.handleIncomingInputBlock(.passwordField)
            case .unknownDisplay:
                store.displayFocusState.surfaceNoticeBanner = """
                Vetro doesn’t know what the Mac shows. Choose a display in Windows.
                """
            }
            let places = places(on: size, store: store)
            let area = try #require(places.frame(of: .message))
            let button = try #require(places.frame(of: .toolButton))
            try await show(store, size: size) { window, frames in
                try await waitForClientCondition(timeout: .seconds(8), label: "the message") {
                    window.layoutIfNeeded()
                    return frames().statusBannerFrame.height >= 70
                }
                let shown = frames().statusBannerFrame
                #expect(message != .passwordField || longScroll(in: window) != nil, "\(view): \(shown)")
                #expect(area.insetBy(dx: -1, dy: -1).contains(shown), "\(view): \(shown) in \(area)")
                #expect(!shown.intersects(button), "\(view): \(shown) and \(button)")
                #expect(shown.height >= 70, "\(view): \(shown)")
            }
            await store.disconnect(reason: "test complete")
        }
    }

    @Test("During the practice, a message shows first, and the card returns [control:message-before-guide]")
    func messageComesBeforeTheCard() async throws {
        let suite = "vetro.test.message-guide.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try await FirstPracticeTests.connect(defaults)
        let place = MessagePlace.workspace(isCovered: false, showsGuide: true)
        #expect(store.messages(in: place).map(\.id.kind) == [.guide])
        store.productivity.menus.notice = "Letter did not run the command."
        #expect(store.messages(in: place).map(\.id.kind) == [.menuNotice])
        store.dismissMenuNotice()
        #expect(store.messages(in: place).map(\.id.kind) == [.guide])
        await store.disconnect(reason: "test complete")
    }

    @Test("A message stays longer when VoiceOver reads it or when it scrolls [control:banner-long-time]")
    func longMessageStaysLonger() {
        let times = [(false, false), (true, false), (false, true)].map { isVoiceOverOn, isScrolling in
            NoticeTimes().time(isVoiceOverOn: isVoiceOverOn, isScrolling: isScrolling)
        }
        #expect(times == [.seconds(6), .seconds(20), .seconds(20)])
    }

    @Test("In Full, a touch on the practice card reaches the picture at the largest text [control:practice-full-touch]")
    func practiceCardTakesNoTouch() async throws {
        let size = CGSize(width: 375, height: 667)
        let suite = "vetro.test.practice-full.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try await FirstPracticeTests.connect(defaults)
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        #expect(store.visibleGuideCard != nil)
        let area = try #require(places(on: size, store: store).frame(of: .message))
        try await show(store, size: size) { window, _ in
            @MainActor func reachesThePicture(_ point: CGPoint) -> Bool {
                window.hitTest(point, with: nil) is IndirectPointerCaptureUIView
            }
            let skip = CGPoint(x: area.maxX - 44, y: area.minY + 34)
            try await waitForClientCondition(timeout: .seconds(8), label: "the card with Skip") {
                window.layoutIfNeeded()
                return !reachesThePicture(skip) && reachesThePicture(CGPoint(x: area.midX, y: area.maxY - 2))
            }
            for share in [0.35, 0.5, 0.75] {
                let point = CGPoint(x: area.midX, y: area.minY + area.height * share)
                #expect(reachesThePicture(point), "\(share)")
            }
        }
        await store.disconnect(reason: "test complete")
    }

    private func connectedStore(view: ScreenView) async throws -> WorkspaceStore {
        let suite = "vetro.test.session-message.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults).store
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: view, isKeyboardShown: true))
        return store
    }

    private func places(on size: CGSize, store: WorkspaceStore) -> SessionPlaces {
        let video = store.videoRenderer.videoSize
        let snapshot = FoldGeometrySnapshot(
            containerSize: size,
            view: store.screenSetup.view,
            isKeyboardShown: store.shownKeyboard == .mac,
            pictureAspect: video.height > 0 ? video.width / video.height : 16.0 / 10.0,
            showsShortcutBar: store.isShortcutBarVisible
        )
        return SessionPlaces(
            layout: FoldGeometryAdapter.computeLayout(for: snapshot),
            snapshot: snapshot,
            canSwapKeyboard: store.canSwapKeyboard,
            messageHeight: .infinity
        )
    }

    private func show(
        _ store: WorkspaceStore,
        size: CGSize,
        _ body: @MainActor (UIWindow, () -> WorkspaceMeasuredFrames) async throws -> Void
    ) async throws {
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: size)) { window in
            var measured = WorkspaceMeasuredFrames()
            let host = UIHostingController(rootView: WorkspaceRootView(
                store: store,
                isPadOverride: false,
                observesHardwareInput: false,
                onMeasuredFramesChange: { measured = $0 }
            ).dynamicTypeSize(.accessibility5))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await body(window) { measured }
        }
    }

    private func longScroll(in root: UIView) -> UIScrollView? {
        if let scroll = root as? UIScrollView, scroll.bounds.height > 0,
           scroll.contentSize.height > scroll.bounds.height + 1 {
            return scroll
        }
        return root.subviews.lazy.compactMap { longScroll(in: $0) }.first
    }
}
