import CoreGraphics
import CoreProtocol
import Foundation
import QuartzCore
import Testing
import UIKit
@testable import VetroClient

@Suite("Two Thumbs in a Session", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ThumbRestSessionTests {
    @Test(
        "Two still thumbs show and hide the keys, and the Mac gets nothing [control:thumb-rest-session]",
        arguments: ScreenModel.allCases,
        [ScreenSurface.picture, .trackpad]
    )
    func restShowsAndHidesTheKeys(model: ScreenModel, surface: ScreenSurface) async throws {
        try await withScreen(model: model, surface: surface) { screen in
            for isShown in [true, false] {
                let thumbs = screen.land()
                #expect(await screen.becomes(isShown))
                #expect(screen.store.thumbRest.rings.isEmpty)
                screen.lift(thumbs, after: 0.28)
            }
            #expect(await screen.sent().isEmpty)
        }
    }

    @Test("A tap of both thumbs stays a right click [control:thumb-rest-right-click]", arguments: ScreenModel.allCases)
    func tapStaysARightClick(model: ScreenModel) async throws {
        try await withScreen(model: model, surface: .picture) { screen in
            screen.store.thumbRest.delays = ThumbRestRuntime.Delays()
            screen.lift(screen.land(), after: 0.1)
            #expect(screen.store.screenSetup.isKeyboardShown == false)
            let buttons = await screen.sent().compactMap { event in
                if case let .pointerButton(button, isDown, _, _) = event, isDown { button } else { nil }
            }
            #expect(buttons == [.right])
        }
    }

    @Test("A move after the rest takes the keys back, with the setup and the field [control:thumb-rest-undo]")
    func moveTakesTheKeysBack() async throws {
        try await withScreen(model: .pointer, surface: .picture) { screen in
            let store = screen.store
            let mac = try #require(store.activeConnectedHostPublicKeyHex)
            let (setup, follow) = (store.screenSetup, store.keyboardFollow.follow)
            let thumbs = screen.land()
            #expect(await screen.becomes(true))
            screen.move(thumbs, by: CGPoint(x: 0, y: -18))
            #expect(store.screenSetup == setup)
            #expect(store.keyboardFollow.follow == follow)
            #expect(ScreenSetupPreference.load(hostKey: mac, from: store.productivityConfig.toolbarDefaults) == setup)
            screen.lift(thumbs, after: 1)
            #expect(!store.screenSetup.isKeyboardShown)
        }
    }

    @Test(
        "After the rest, a small move, a moved trackpad and the last thumb send nothing [control:thumb-rest-quiet]",
        arguments: ScreenModel.allCases,
        ScreenSurface.allCases
    )
    func restStaysQuiet(model: ScreenModel, surface: ScreenSurface) async throws {
        try await withScreen(model: model, surface: surface) { screen in
            let thumbs = screen.land()
            #expect(await screen.becomes(true))
            screen.move(thumbs, by: CGPoint(x: 0, y: -14))
            screen.move(thumbs, by: CGPoint(x: 0, y: 14))
            if surface == .trackpad {
                screen.view.frame = CGRect(x: 332, y: 0, width: 210, height: 402)
                screen.move(thumbs, by: CGPoint(x: 1, y: 0))
            }
            screen.lift([thumbs[0]], after: 0.6)
            screen.move([thumbs[1]], by: CGPoint(x: -9, y: 9))
            screen.lift([thumbs[1]], after: 0.7)
            #expect(await screen.sent().isEmpty)
            #expect(screen.store.screenSetup.isKeyboardShown)
        }
    }

    @Test(
        "The move that takes the change back can scroll the Mac [control:thumb-rest-scroll]",
        arguments: ScreenModel.allCases,
        ScreenSurface.allCases
    )
    func moveBecomesAScroll(model: ScreenModel, surface: ScreenSurface) async throws {
        try await withScreen(model: model, surface: surface) { screen in
            let thumbs = screen.land()
            #expect(await screen.becomes(true))
            if surface == .trackpad {
                screen.view.frame = CGRect(x: 332, y: 0, width: 210, height: 402)
            }
            screen.move(thumbs, by: CGPoint(x: 0, y: -20))
            #expect(!screen.store.screenSetup.isKeyboardShown)
            screen.view.frame = CGRect(origin: .zero, size: Self.size)
            screen.move(thumbs, by: CGPoint(x: 0, y: -14))
            screen.move(thumbs, by: CGPoint(x: 0, y: -14))
            let scrolls = await screen.sent().compactMap(Self.scroll)
            #expect(!scrolls.isEmpty)
            #expect(scrolls.allSatisfy { $0.dx == 0 }, "\(scrolls)")
            screen.lift(thumbs, after: 1)
        }
    }

    private static func scroll(_ event: InputEvent) -> CGVector? {
        if case let .scroll(x, y, _, _) = event { CGVector(dx: CGFloat(x), dy: CGFloat(y)) } else { nil }
    }

    @Test(
        "A pinch stops a rest, and after a rest it takes the change back [control:thumb-rest-pinch]",
        arguments: ScreenSurface.allCases,
        [true, false]
    )
    func pinchEndsTheRest(surface: ScreenSurface, isComplete: Bool) async throws {
        try await withScreen(model: .pointer, surface: surface) { screen in
            let rest = isComplete ? Duration.zero : .milliseconds(60)
            screen.store.thumbRest.delays = ThumbRestRuntime.Delays(ring: .zero, rest: rest)
            let thumbs = screen.land()
            if isComplete {
                #expect(await screen.becomes(true))
            }
            screen.pinch()
            try await Task.sleep(for: .milliseconds(90))
            #expect(!screen.store.screenSetup.isKeyboardShown)
            #expect(screen.store.thumbRest.changeCount == (isComplete ? 1 : 0))
            screen.lift(thumbs, after: 1)
        }
    }

    @Test(
        "The automatic keyboard knows the new field after the change goes back [control:thumb-rest-new-field]"
    )
    func takeBackKeepsTheNewField() async throws {
        try await withScreen(model: .pointer, surface: .picture) { screen in
            let store = screen.store
            store.handleIncomingTextFocus(TextFocus(field: 1, isOneLine: true, cursor: nil))
            let thumbs = screen.land()
            #expect(await screen.becomes(true))
            store.handleIncomingTextFocus(TextFocus(field: 2, isOneLine: true, cursor: nil))
            screen.move(thumbs, by: CGPoint(x: 0, y: -18))
            #expect(store.keyboardFollow.follow.field == 2)
            #expect(store.keyboardFollow.follow.closedField == nil)
            screen.lift(thumbs, after: 1)
        }
    }

    @Test("After the change goes back, an automatic keyboard still closes by itself [control:thumb-rest-automatic]")
    func takeBackKeepsTheAutomaticKeyboard() async throws {
        try await withScreen(model: .pointer, surface: .picture) { screen in
            let store = screen.store
            store.handleIncomingTextFocus(nil)
            store.handleIncomingTextFocus(TextFocus(field: 1, isOneLine: true, cursor: nil))
            #expect(await screen.becomes(true))
            let thumbs = screen.land()
            #expect(await screen.becomes(false))
            screen.move(thumbs, by: CGPoint(x: 0, y: -18))
            #expect(store.screenSetup.isKeyboardShown)
            #expect(store.keyboardFollow.follow.isOpenByItself)
            screen.lift(thumbs, after: 1)
        }
    }

    @Test("A keyboard that opens by itself during the rest stays open [control:thumb-rest-sets]")
    func restSetsAndNeverToggles() async throws {
        try await withScreen(model: .pointer, surface: .picture) { screen in
            screen.store.thumbRest.delays = ThumbRestRuntime.Delays(ring: .milliseconds(40), rest: .milliseconds(80))
            let changes = screen.store.thumbRest.changeCount
            let thumbs = screen.land()
            screen.store.showKeyboard(true)
            try await waitForClientCondition(label: "the end of the rest") {
                screen.store.thumbRest.changeCount == changes + 1
            }
            #expect(screen.store.screenSetup.isKeyboardShown)
            screen.lift(thumbs, after: 1)
        }
    }

    enum Obstacle: CaseIterable {
        case narrowScreen
        case lockedDrag
        case clickKey
        case mouseButton
        case macKey
        case pencil
        case openTools
        case sheet
        case viewOnly
        case lockedMac
    }

    @Test(
        "Nothing changes while a hand is busy or the Mac refuses input [control:thumb-rest-off]",
        arguments: Obstacle.allCases,
        ScreenSurface.allCases
    )
    func busyHandStopsTheRest(obstacle: Obstacle, surface: ScreenSurface) async throws {
        try await withScreen(model: .pointer, surface: surface) { screen in
            let store = screen.store
            store.thumbRest.delays = ThumbRestRuntime.Delays(ring: .zero, rest: .milliseconds(40))
            switch obstacle {
            case .narrowScreen: store.thumbRest.hasKeyHalves = false
            case .lockedDrag: #expect(store.lockDrag())
            case .clickKey: store.setMouseButtonFromKey(isDown: true)
            case .mouseButton:
                _ = store.physicalPointerTracker.handleIndirectPointerBegan(
                    location: .zero, in: Self.size, buttons: [.left], cursor: &store.cursorState
                )
            case .macKey: store.macKeysChanged(isDown: true)
            case .pencil: store.pencilHovers(isNear: true, on: .picture)
            case .openTools: store.toolFanChanged(isOpen: true)
            case .sheet: await store.setModalPresented(true)
            case .viewOnly:
                store.connectionState = .connected(hostName: "Mac", displays: [], hostInputEnabled: false)
            case .lockedMac:
                store.macUnlockState.hostLockState = HostLockStatePayload(
                    isScreenLocked: true, isRemoteUnlockEnabled: false, isRemoteUnlockConfigured: false
                )
            }
            try await expectNoRest(on: screen)
        }
    }

    enum Tool: CaseIterable {
        case pencil
        case simulatorFingers
        case gamepad
    }

    @Test(
        "With a tool on the picture or the gamepad, two thumbs change no keyboard [control:thumb-rest-tools]",
        arguments: Tool.allCases,
        ScreenSurface.allCases
    )
    func toolStopsTheRest(tool: Tool, surface: ScreenSurface) async throws {
        try await withScreen(model: .touch, surface: surface) { screen in
            let store = screen.store
            store.thumbRest.delays = ThumbRestRuntime.Delays(ring: .zero, rest: .milliseconds(40))
            #expect(store.canRestThumbs)
            store.productivity.devices.simulator = .ready
            switch tool {
            case .pencil: store.setPencil(isOn: true)
            case .simulatorFingers: store.setSimulatorFingers(isOn: true)
            case .gamepad: store.setGamepad(isOn: true)
            }
            try await expectNoRest(on: screen)
        }
    }

    private func expectNoRest(on screen: Screen) async throws {
        let store = screen.store
        #expect(!store.canRestThumbs)
        let thumbs = screen.land()
        try await Task.sleep(for: .milliseconds(15))
        #expect(store.thumbRest.rings.isEmpty)
        try await Task.sleep(for: .milliseconds(60))
        #expect(!store.screenSetup.isKeyboardShown)
        #expect(store.thumbRest.changeCount == 0)
        screen.lift(thumbs, after: 1)
    }

    @Test(
        "VoiceOver shows and hides the keyboard with an action [control:keyboard-action]",
        arguments: ScreenSurface.allCases
    )
    func actionShowsAndHidesTheKeyboard(surface: ScreenSurface) async throws {
        try await withScreen(model: .touch, surface: surface) { screen in
            for (name, isShown) in [("Show Keyboard", true), ("Hide Keyboard", false)] {
                screen.syncAccessibility()
                let action = try #require(screen.view.accessibilityCustomActions?.last)
                #expect(action.name == name)
                #expect(action.actionHandler?(action) == true)
                #expect(screen.store.screenSetup.isKeyboardShown == isShown)
            }
        }
    }

    private static let size = CGSize(width: 874, height: 402)

    func withScreen(
        model: ScreenModel,
        surface: ScreenSurface,
        _ body: @MainActor (Screen) async throws -> Void
    ) async throws {
        let suite = "vetro.test.thumb-rest.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults)
        let store = fixture.store
        store.hardwareKeyboardChanged(isConnected: false)
        store.applyScreenSetup(ScreenSetup(model: model, view: .full, isKeyboardShown: false))
        store.thumbRest.hasKeyHalves = true
        store.thumbRest.delays = ThumbRestRuntime.Delays(ring: .zero, rest: .zero)
        let earlier = await fixture.transport.sentInputEvents.count
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: Self.size)) { window in
            let view = switch surface {
            case .picture:
                IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: model == .pointer)
            case .trackpad: TrackpadControlUIView(store: store)
            }
            view.frame = window.bounds
            window.addSubview(view)
            try await body(Screen(store: store, view: view) {
                await store.sendQueueTail?.value
                return await Array(fixture.transport.sentInputEvents.dropFirst(earlier))
            })
        }
        await store.disconnect(reason: "test complete")
    }
}

extension ThumbRestSessionTests {
    @MainActor
    struct Screen {
        let store: WorkspaceStore
        let view: UIView
        let sent: () async -> [InputEvent]

        private var recognizer: ThumbRestRecognizer? {
            view.gestureRecognizers?.compactMap { $0 as? ThumbRestRecognizer }.first
        }

        func land(apart seconds: TimeInterval = 0) -> [RestTouch] {
            let first = CACurrentMediaTime() - 0.32
            let thumbs = [(112, first), (762, first + seconds)].map { place, time in
                RestTouch(location: CGPoint(x: place, y: 160), timestamp: time)
            }
            for thumb in thumbs {
                view.touchesBegan([thumb], with: SyntheticTouchEvent(at: thumb.timestamp))
                recognizer?.touchesBegan([thumb], with: UIEvent())
            }
            return thumbs
        }

        func landOne() -> RestTouch {
            let finger = RestTouch(location: CGPoint(x: 400, y: 160), timestamp: CACurrentMediaTime())
            view.touchesBegan([finger], with: SyntheticTouchEvent(at: finger.timestamp))
            return finger
        }

        func place(_ frame: CGRect) {
            view.frame = frame
            view.layoutIfNeeded()
        }

        func buttons() async -> [Bool] {
            await sent().compactMap { event in
                if case let .pointerButton(.left, isDown, _, _) = event { isDown } else { nil }
            }
        }

        func cancel(_ fingers: [RestTouch]) {
            view.touchesCancelled(Set(fingers), with: nil)
        }

        func move(_ thumbs: [RestTouch], by step: CGPoint) {
            for thumb in thumbs {
                thumb.location = CGPoint(x: thumb.location.x + step.x, y: thumb.location.y + step.y)
                view.touchesMoved([thumb], with: SyntheticTouchEvent(at: thumb.timestamp + 0.4))
                recognizer?.touchesMoved([thumb], with: UIEvent())
            }
        }

        func lift(_ thumbs: [RestTouch], after seconds: TimeInterval) {
            for thumb in thumbs {
                view.touchesEnded([thumb], with: SyntheticTouchEvent(at: thumb.timestamp + seconds))
                recognizer?.touchesEnded([thumb], with: UIEvent())
            }
        }

        func pinch() {
            if let picture = view as? IndirectPointerCaptureUIView {
                picture.beginPinch(at: CGPoint(x: 400, y: 160), touchCount: 2, canZoom: true)
            }
            (view as? TrackpadControlUIView)?.handleContentPinch(state: .began, scale: 1.1)
        }

        func becomes(_ isShown: Bool) async -> Bool {
            for _ in 0 ..< 2000 where store.screenSetup.isKeyboardShown != isShown {
                try? await Task.sleep(for: .milliseconds(1))
            }
            return store.screenSetup.isKeyboardShown == isShown
        }

        func syncAccessibility() {
            (view as? IndirectPointerCaptureUIView)?.syncAccessibility()
            (view as? TrackpadControlUIView)?.syncAccessibility()
        }
    }

    final class RestTouch: UITouch {
        var location: CGPoint
        private let landedAt: TimeInterval

        init(location: CGPoint, timestamp: TimeInterval) {
            self.location = location
            landedAt = timestamp
            super.init()
        }

        override var type: UITouch.TouchType {
            .direct
        }

        override var timestamp: TimeInterval {
            landedAt
        }

        override func location(in view: UIView?) -> CGPoint {
            view?.convert(location, from: nil) ?? location
        }
    }
}
