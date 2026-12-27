import CoreGraphics
import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import InputEngine

@Suite("Two Fingers in the iPhone Simulator")
struct SimulatorFingersTests {
    private static let session = UUID()
    private static let frontApps: [((String?, String?), SimulatorInFront)] = [
        (("com.apple.dt.Devices", "27.3"), SimulatorInFront.ready(optionStaysDown: false)),
        (("com.apple.dt.Devices", "27.10"), .ready(optionStaysDown: false)),
        (("com.apple.dt.Devices", "28.0"), .ready(optionStaysDown: false)),
        (("com.apple.dt.Devices", "27.2"), .needsNewerXcode),
        (("com.apple.dt.Devices", nil), .needsNewerXcode),
        (("com.apple.iphonesimulator", "26.4"), .ready(optionStaysDown: true)),
        (("com.apple.dt.Xcode", "27.3"), .none),
        ((nil, nil), .none)
    ]
    private static let phase = SessionPhase.active(peerID: "iphone", inputEnabled: true, activeDisplayID: 1)

    @Test("A pinch starts at the middle of the simulated screen and keeps its distance [control:sim-fingers-pinch]")
    func pinchKeepsTheDistance() async throws {
        let mac = FakeSimulatorMac(screen: CGRect(x: 100, y: 100, width: 400, height: 800))
        let engine = try await engine(on: mac)

        try await send(fingers((250, 300), (250, 500)), to: engine)
        try await send(fingers((250, 250), (250, 550)), to: engine)
        try await send(nil, to: engine)

        #expect(mac.actions == [
            .mouseButton(button: .left, isDown: true, x: 300, y: 400, modifiers: [.option]),
            .mouseDragged(button: .left, x: 300, y: 350, modifiers: [.option]),
            .mouseButton(button: .left, isDown: false, x: 300, y: 350)
        ])
        #expect(await engine.hasHeldInputs == false)
    }

    @Test("The Simulator gets the slide, the turn and the distance of the fingers [control:sim-fingers-follow]")
    func simulatorFollowsTheFingers() async throws {
        var random = Steps(state: 163)
        for _ in 0 ..< 200 {
            let mac = FakeSimulatorMac(screen: CGRect(x: 100, y: 100, width: 400, height: 800))
            let engine = try await engine(on: mac)
            var (first, second) = ((220.0, 420.0), (380.0, 580.0))
            let start = (first, second)
            try await send(fingers(first, second), to: engine)
            for _ in 0 ..< 12 {
                first = (first.0 + random.next(9), first.1 + random.next(9))
                second = (second.0 + random.next(9), second.1 + random.next(9))
                let before = mac.actions.count
                try await send(fingers(first, second), to: engine)
                #expect(mac.actions.count - before <= 1)
            }
            try await send(nil, to: engine)

            let touches = try #require(mac.lastTouches)
            let slide = (
                middle(first, second).0 - middle(start.0, start.1).0,
                middle(first, second).1 - middle(start.0, start.1).1
            )
            #expect(abs(touches.first.x - touches.second.x - (first.0 - second.0)) <= 2)
            #expect(abs(touches.first.y - touches.second.y - (first.1 - second.1)) <= 2)
            #expect(abs((touches.first.x + touches.second.x) / 2 - 300 - slide.0) <= 2)
            #expect(abs((touches.first.y + touches.second.y) / 2 - 500 - slide.1) <= 2)
            #expect(mac.touchesNow == nil)
        }
    }

    @Test("The older Simulator app gets a held Option key, and each end lifts it [control:sim-fingers-older-app]")
    func olderAppGetsTheOptionKey() async throws {
        let down: [InjectedHIDAction] = [
            .modifierFlags([.option]),
            .mouseMove(x: 300, y: 400, modifiers: [.option]),
            .mouseButton(button: .left, isDown: true, x: 300, y: 400, modifiers: [.option])
        ]
        let up: [InjectedHIDAction] = [
            .mouseButton(button: .left, isDown: false, x: 300, y: 400),
            .modifierFlags([])
        ]
        for endsTheSession in [false, true] {
            let mac = FakeSimulatorMac(screen: CGRect(x: 100, y: 100, width: 400, height: 800))
            mac.set(.ready(optionStaysDown: true))
            let engine = try await engine(on: mac)
            try await send(fingers((250, 300), (250, 500)), to: engine)
            if endsTheSession {
                await engine.endSession(reason: .disconnect)
            } else {
                try await send(nil, to: engine)
            }
            #expect(mac.actions == down + up)
            #expect(await engine.activeModifiers.isEmpty)
        }
    }

    @Test(
        "Device Hub needs version 27.3, and the older Simulator app needs none [control:sim-front-version]",
        arguments: Self.frontApps
    )
    func frontAppDecides(app: (String?, String?), expected: SimulatorInFront) {
        #expect(SimulatorInFront(bundleID: app.0, version: app.1) == expected)
    }

    @Test("With no known screen, the first finger starts the pinch at its own place [control:sim-fingers-no-screen]")
    func unknownScreenStartsAtTheFinger() async throws {
        let mac = FakeSimulatorMac(screen: nil)
        let engine = try await engine(on: mac)
        try await send(fingers((250, 300), (250, 500)), to: engine)
        #expect(mac.actions == [.mouseButton(button: .left, isDown: true, x: 250, y: 300, modifiers: [.option])])
    }

    @Test(
        "Another app, an older Xcode, View-Only or a place beside the screen gives 0 events [control:sim-fingers-gate]"
    )
    func closedGateGivesNothing() async throws {
        let mac = FakeSimulatorMac(screen: CGRect(x: 100, y: 100, width: 400, height: 800))
        let engine = try await engine(on: mac)
        let inside = fingers((250, 300), (250, 500))
        for front in [SimulatorInFront.none, .needsNewerXcode] {
            mac.set(front)
            await #expect(throws: InputEngineError.focusedApplicationNotFrontmost) { try await send(inside, to: engine)
            }
        }
        mac.set(.ready(optionStaysDown: false))
        let blocked = SessionPhase.active(peerID: "iphone", inputEnabled: false, activeDisplayID: 1)
        await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
            try await send(inside, to: engine, phase: blocked)
        }
        for beside in [
            fingers((50, 300), (250, 500)),
            fingers((250, 300), (900, 500)),
            fingers((600, 300), (800, 300)),
            fingers((450, 300), (520, 300))
        ] {
            try await send(beside, to: engine)
            let reads = mac.screenReads
            try await send(inside, to: engine)
            #expect(mac.actions.isEmpty)
            #expect(mac.screenReads == reads)
            try await send(nil, to: engine)
        }
        try await send(inside, to: engine)
        #expect(mac.actions.count == 1)
    }

    @Test("Each end lifts both fingers and leaves 0 modifier keys [control:sim-fingers-release]")
    func eachEndLiftsTheFingers() async throws {
        let up = InjectedHIDAction.mouseButton(button: .left, isDown: false, x: 300, y: 400)
        let ends: [@Sendable (InputEngine, FakeSimulatorMac) async throws -> Void] = [
            { engine, _ in await engine.endSession(reason: .disconnect) },
            { engine, _ in await engine.setInputEnabled(false) },
            { engine, _ in _ = try await engine.beginSurfaceChange(sessionID: Self.session, reason: .selection) },
            { engine, _ in await engine.releaseHeldInputsIfNeeded(reason: .screenLocked) },
            { engine, mac in
                mac.set(.none)
                try? await self.send(self.fingers((250, 310), (250, 490)), to: engine)
            }
        ]
        for end in ends {
            let mac = FakeSimulatorMac(screen: CGRect(x: 100, y: 100, width: 400, height: 800))
            let engine = try await engine(on: mac)
            try await send(fingers((250, 300), (250, 500)), to: engine)
            try await end(engine, mac)
            #expect(mac.actions.last == up)
            #expect(mac.actions.count == 2)
            #expect(await engine.hasHeldInputs == false)
            #expect(await engine.activeModifiers.isEmpty)
            #expect(mac.touchesNow == nil)
        }
    }

    @Test("A window over the place of the press stops the gesture [control:sim-fingers-covered]")
    func coveredPlaceGivesNothing() async throws {
        let mac = FakeSimulatorMac(
            screen: CGRect(x: 100, y: 100, width: 400, height: 800),
            cover: CGRect(x: 280, y: 380, width: 40, height: 40)
        )
        let engine = try await engine(on: mac)
        try await send(fingers((250, 300), (250, 500)), to: engine)
        #expect(mac.actions.isEmpty)
        #expect(await engine.hasHeldInputs)
        await engine.releaseHeldInputsIfNeeded(reason: .screenLocked)
        try await send(fingers((150, 200), (450, 700)), to: engine)
        #expect(mac.actions.count == 1)
    }

    @Test(
        "A key during the gesture keeps the Option key of the older Simulator app [control:sim-fingers-typing]",
        arguments: [true, false]
    )
    func typingKeepsTheOptionKey(optionStaysDown: Bool) async throws {
        let mac = FakeSimulatorMac(screen: CGRect(x: 100, y: 100, width: 400, height: 800))
        mac.set(.ready(optionStaysDown: optionStaysDown))
        let engine = try await engine(on: mac)
        try await send(fingers((250, 300), (250, 500)), to: engine)
        mac.clear()
        try await send(event: .key(scancode: 0x38, isDown: true, modifiers: [.shift]), to: engine)
        try await send(event: .key(scancode: 0x38, isDown: false, modifiers: []), to: engine)
        try await send(event: .key(scancode: 0x00, isDown: true, modifiers: []), to: engine)
        try await send(event: .key(scancode: 0x00, isDown: false, modifiers: []), to: engine)
        let held: KeyModifiers = optionStaysDown ? [.option] : []
        #expect(mac.actions == [
            .key(scancode: 0x38, isDown: true, modifiers: held.union(.shift)),
            .key(scancode: 0x38, isDown: false, modifiers: held),
            .key(scancode: 0x00, isDown: true, modifiers: held),
            .key(scancode: 0x00, isDown: false, modifiers: held)
        ])
        mac.clear()
        await engine.endSession(reason: .disconnect)
        let lift = InjectedHIDAction.mouseButton(button: .left, isDown: false, x: 300, y: 400)
        #expect(mac.actions == (optionStaysDown ? [lift, .modifierFlags([])] : [lift]))
    }

    @Test("A release that fails goes out with the next message [control:sim-fingers-retry]")
    func failedReleaseGoesOutLater() async throws {
        let mac = FakeSimulatorMac(screen: CGRect(x: 100, y: 100, width: 400, height: 800))
        let engine = try await engine(on: mac)
        try await send(event: .key(scancode: 0x38, isDown: true, modifiers: [.shift]), to: engine)
        mac.clear()
        mac.failNext()
        await #expect(throws: InputEngineError.self) { try await send(fingers((250, 300), (250, 500)), to: engine) }
        #expect(mac.actions.isEmpty)
        try await send(fingers((250, 300), (250, 500)), to: engine)
        #expect(mac.actions.first == .key(scancode: 0x38, isDown: false, modifiers: []))

        mac.failNext()
        await #expect(throws: InputEngineError.self) { try await send(nil, to: engine) }
        await engine.releaseAllInputs(reason: .disconnect)
        #expect(mac.actions.last == .mouseButton(button: .left, isDown: false, x: 300, y: 400))
    }

    @Test("After an end, the pointer moves again, and the next fingers press again [control:sim-fingers-again]")
    func inputWorksAfterAnEnd() async throws {
        let mac = FakeSimulatorMac(screen: CGRect(x: 100, y: 100, width: 400, height: 800))
        let engine = try await engine(on: mac)
        try await send(fingers((250, 300), (250, 500)), to: engine)
        await engine.releaseHeldInputsIfNeeded(reason: .screenLocked)
        mac.clear()
        try await send(event: .pointerMove(normalizedX: 0.25, normalizedY: 0.25), to: engine)
        try await send(fingers((250, 300), (250, 500)), to: engine)
        #expect(mac.actions == [
            .mouseMove(x: 256, y: 256),
            .mouseButton(button: .left, isDown: true, x: 300, y: 400, modifiers: [.option])
        ])
    }

    @Test("A held key goes up first, and the pointer cannot move a finger [control:sim-fingers-alone]")
    func otherInputDoesNotMoveTheFingers() async throws {
        let mac = FakeSimulatorMac(screen: CGRect(x: 100, y: 100, width: 400, height: 800))
        let engine = try await engine(on: mac)
        try await send(event: .key(scancode: 0x38, isDown: true, modifiers: [.shift]), to: engine)
        mac.clear()
        try await send(fingers((250, 300), (250, 500)), to: engine)
        try await send(event: .pointerMove(normalizedX: 0.75, normalizedY: 0.75), to: engine)
        try await send(event: .pointerButton(button: .left, isDown: false, normalizedX: 0, normalizedY: 0), to: engine)
        #expect(mac.actions == [
            .key(scancode: 0x38, isDown: false, modifiers: []),
            .modifierFlags([]),
            .mouseButton(button: .left, isDown: true, x: 300, y: 400, modifiers: [.option])
        ])
        try await send(event: .key(scancode: 0x00, isDown: true, modifiers: []), to: engine)
        try await send(nil, to: engine)
        #expect(await engine.heldKeyCount == 1)
    }

    #if os(macOS)
        @Test("Each mouse event has the mark that macOS must not join it, from each source [control:sim-fingers-flags]")
        func mouseEventsKeepTheirMark() throws {
            for state in [CGEventSourceStateID.hidSystemState, .privateState] {
                for type in [CGEventType.leftMouseDragged, .mouseMoved] {
                    for modifiers in [KeyModifiers.option.union(.shift), []] {
                        let event = try #require(CGEventInjector.makeMouseEvent(
                            source: CGEventSource(stateID: state),
                            type: type,
                            button: .left,
                            point: GlobalPointerPoint(x: 1, y: 1),
                            modifiers: modifiers
                        ))
                        #expect(event.flags.contains(.maskNonCoalesced))
                        if !modifiers.isEmpty {
                            #expect(event.flags == [.maskAlternate, .maskShift, .maskNonCoalesced])
                        }
                    }
                }
            }
        }
    #endif

    private func middle(_ first: (Double, Double), _ second: (Double, Double)) -> (Double, Double) {
        ((first.0 + second.0) / 2, (first.1 + second.1) / 2)
    }

    private func fingers(_ first: (Double, Double), _ second: (Double, Double)) -> SimulatorFingers {
        func point(_ place: (Double, Double)) -> TouchPoint {
            TouchPoint(x: Float(place.0 / 1024), y: Float(place.1 / 1024))
        }
        return SimulatorFingers(first: point(first), second: point(second))
    }

    private func send(_ fingers: SimulatorFingers?, to engine: InputEngine, phase: SessionPhase = phase) async throws {
        try await send(event: .device(.simulatorFingers(fingers)), to: engine, phase: phase)
    }

    private func send(event: InputEvent, to engine: InputEngine, phase: SessionPhase = phase) async throws {
        let input = try SurfaceInput(surfaceRevision: 1, event: event)
        try await engine.handleSurfaceInput(input, sessionID: Self.session, sessionPhase: phase)
    }

    private func engine(on mac: FakeSimulatorMac) async throws -> InputEngine {
        let engine = InputEngine(
            injector: mac,
            permissionChecker: mac,
            sessionSecurityChecker: mac,
            clickTiming: ClickTiming(now: { 0 }, doubleClickInterval: { -1 }),
            simulator: mac
        )
        await engine.activateSession(Self.session, inputEnabled: true)
        let token = try await engine.beginSurfaceChange(sessionID: Self.session, reason: .selection)
        let bounds = DisplayBounds(originX: 0, originY: 0, width: 1024, height: 1024)
        #expect(await engine.commitSurface(.display(surface: token, id: 1, bounds: bounds), token: token))
        mac.clear()
        return engine
    }
}

private struct Steps {
    var state: UInt64

    mutating func next(_ reach: Int) -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(Int(state >> 40) % (2 * reach + 1) - reach)
    }
}

private final class FakeSimulatorMac: HIDEventInjector, AccessibilityPermissionChecking, InputSessionSecurityChecking,
    SimulatorFinding {
    private struct Hub {
        var actions: [InjectedHIDAction] = []
        var front = SimulatorInFront.ready(optionStaysDown: false)
        var screenReads = 0
        var failsNext = false
        var pivot: CGPoint?
        var pointer = CGPoint.zero
        var last: (first: CGPoint, second: CGPoint)?
    }

    private let hub = Mutex(Hub())
    private let area: CGRect?
    private let cover: CGRect?

    init(screen: CGRect?, cover: CGRect? = nil) {
        area = screen
        self.cover = cover
    }

    var actions: [InjectedHIDAction] {
        hub.withLock { $0.actions }
    }

    var screenReads: Int {
        hub.withLock { $0.screenReads }
    }

    var lastTouches: (first: CGPoint, second: CGPoint)? {
        hub.withLock { $0.last }
    }

    var touchesNow: CGPoint? {
        hub.withLock { $0.pivot }
    }

    func clear() {
        hub.withLock { $0.actions.removeAll() }
    }

    func set(_ front: SimulatorInFront) {
        hub.withLock { $0.front = front }
    }

    func inFront() -> SimulatorInFront {
        hub.withLock { $0.front }
    }

    func screen(at point: GlobalPointerPoint) -> SimulatedScreenAnswer {
        hub.withLock { $0.screenReads += 1 }
        let place = CGPoint(x: point.x, y: point.y)
        guard let area,
              let rect = try? SurfaceRect(x: area.minX, y: area.minY, width: area.width, height: area.height)
        else {
            return .noAnswer
        }
        return area.contains(place) && cover?.contains(place) != true ? .screen(rect) : .beside
    }

    func failNext() {
        hub.withLock { $0.failsNext = true }
    }

    func isAccessibilityTrusted() -> Bool {
        true
    }

    func isScreenLocked() -> Bool {
        false
    }

    func isSecureEventInputEnabled() -> Bool {
        false
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        let fails = hub.withLock { hub in
            defer { hub.failsNext = false }
            return hub.failsNext
        }
        guard !fails else {
            throw .eventCreationFailed("planned")
        }
        hub.withLock { hub in
            hub.actions.append(action)
            switch action {
            case let .mouseButton(click) where click.isDown:
                hub.pivot = click.modifiers.contains(.option) ? area.map { CGPoint(x: $0.midX, y: $0.midY) } : nil
                hub.pointer = CGPoint(x: click.x, y: click.y)
            case .mouseButton:
                hub.pivot = nil
                return
            case let .mouseDragged(_, x, y, modifiers):
                if modifiers.contains(.shift), let pivot = hub.pivot {
                    hub.pivot = CGPoint(x: pivot.x + x - hub.pointer.x, y: pivot.y + y - hub.pointer.y)
                }
                hub.pointer = CGPoint(x: x, y: y)
            default:
                return
            }
            hub.last = hub.pivot.map { pivot in
                (hub.pointer, CGPoint(x: 2 * pivot.x - hub.pointer.x, y: 2 * pivot.y - hub.pointer.y))
            }
        }
    }
}
