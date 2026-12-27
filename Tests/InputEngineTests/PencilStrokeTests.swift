#if os(macOS)
    import AppKit
    import CoreProtocol
    import Foundation
    import Synchronization
    import Testing
    @testable import InputEngine

    @Suite("The Pencil on the Mac")
    struct PencilStrokeTests {
        private static let session = UUID()
        private static let nextPlace = [
            "away": ["enter": "near"],
            "near": ["hover": "near", "down": "down", "leave": "away"],
            "down": ["drag": "down", "up": "near"]
        ]
        private static let phase = SessionPhase.active(peerID: "ipad", inputEnabled: true, activeDisplayID: 1)

        @Test("A stroke comes near, presses, draws each sample, lifts and goes away [control:pencil-stroke-order]")
        func strokeHasItsOrder() async throws {
            let mac = PenLog()
            let engine = try await engine(on: mac)
            try await send(.hover(sample(0.5)), to: engine)
            try await send(.down([sample(0.5, pressure: 0.25), sample(0.25, pressure: 0.5)]), to: engine)
            try await send(.move([sample(0.125, pressure: 1), sample(0.25, pressure: 0)]), to: engine)
            try await send(.up([sample(0.5, pressure: 0.5), sample(0.75, pressure: 0.5)]), to: engine)
            try await send(.leave, to: engine)
            #expect(mac.names == [
                "enter 500 0.0", "hover 500 0.0", "down 500 0.25", "drag 250 0.5", "drag 125 1.0", "drag 250 0.004",
                "drag 500 0.5", "up 750 0.0", "leave 750 0.0"
            ])
        }

        @Test("A Mac app reads the pressure, the tilt and the pen from the event [control:pencil-event]")
        @MainActor
        func appReadsTheStroke() throws {
            let point = PenPoint(x: 100.5, y: 200.25, pressure: 0.625, tiltX: 0.5, tiltY: -0.25)
            for (action, type) in [
                (PenAction.hover(point), NSEvent.EventType.mouseMoved), (.down(point, clickCount: 2), .leftMouseDown),
                (.drag(point), .leftMouseDragged), (.up(point, clickCount: 2), .leftMouseUp)
            ] {
                let read = try event(action, modifiers: [.shift])
                #expect(read.type == type)
                #expect(read.subtype == .tabletPoint)
                #expect(abs(read.tilt.x - 0.5) < 0.001 && abs(read.tilt.y + 0.25) < 0.001)
                #expect(read.modifierFlags.contains(.shift))
                if type != .mouseMoved {
                    #expect(abs(read.pressure - 0.625) < 0.0001)
                }
                if type == .leftMouseDown {
                    #expect(read.clickCount == 2)
                }
            }
            for (action, isEntering) in [(PenAction.enter(point), true), (.leave(point), false)] {
                let read = try event(action, modifiers: [])
                #expect(read.type == .tabletProximity)
                #expect(read.isEnteringProximity == isEntering)
                #expect(read.pointingDeviceType == .pen)
                let drawn = try event(.drag(point), modifiers: [])
                #expect(read.deviceID == drawn.deviceID)
                #expect(read.pointingDeviceID == drawn.pointingDeviceID)
            }
        }

        @Test("The tilt follows the angles of the Pencil [control:pencil-tilt]", arguments: [
            (90.0, 0.0, 0.0, 0.0), (45, 0, 0.5, 0), (45, 90, 0, -0.5), (45, 180, -0.5, 0), (45, 270, 0, 0.5),
            (0, 0, 0.989, 0), (0, 90, 0, -0.989), (0, 180, -0.989, 0), (0, 270, 0, 0.989)
        ])
        func tiltFollowsTheAngles(altitude: Double, azimuth: Double, tiltX: Double, tiltY: Double) {
            let sample = PencilSample(
                point: TouchPoint(x: 0, y: 0),
                pressure: 1,
                altitudeAngle: altitude * .pi / 180,
                azimuthAngle: azimuth * .pi / 180
            )
            let point = PenPoint(sample, at: GlobalPointerPoint(x: 0, y: 0), isTipDown: true)
            #expect(abs(point.tiltX - tiltX) < 0.01)
            #expect(abs(point.tiltY - tiltY) < 0.01)
        }

        @Test("In View-Only, 0 pen events reach the Mac, and each end lifts the pen [control:pencil-gate]")
        func eachEndLiftsThePen() async throws {
            let mac = PenLog()
            let engine = try await engine(on: mac)
            let blocked = SessionPhase.active(peerID: "ipad", inputEnabled: false, activeDisplayID: 1)
            for input in [PencilInput.hover(sample(0.5)), .down([sample(0.5)]), .cancel, .leave] {
                await #expect(throws: InputEngineError.protocolViolation(.inputDisabledByHost)) {
                    try await send(input, to: engine, phase: blocked)
                }
            }
            #expect(mac.names.isEmpty)

            try await send(.down([sample(0.5)]), to: engine)
            await engine.releaseHeldInputsIfNeeded(reason: .screenLocked)
            #expect(mac.names.suffix(2) == ["up 500 0.0", "leave 500 0.0"])
            try await send(.move([sample(0.25)]), to: engine)
            #expect(mac.names.count == 4)

            try await send(.hover(sample(0.5)), to: engine)
            #expect(await engine.hasHeldInputs)
            await engine.releaseHeldInputsIfNeeded(reason: .secureEventInputActive)
            #expect(mac.names.last == "leave 500 0.0")
            #expect(await engine.hasHeldInputs == false)
        }

        @Test("A mouse button lifts before the pen presses, and no mouse moves the pen [control:pencil-alone]")
        func otherPointersStayOut() {
            let bounds = DisplayBounds(originX: 0, originY: 0, width: 1000, height: 1000)
            var held = HeldInputTracker()
            func button(isDown: Bool) -> InputEvent {
                .pointerButton(button: .right, isDown: isDown, normalizedX: 0.25, normalizedY: 0.5)
            }
            let place = GlobalPointerPoint(x: 500, y: 500)
            _ = held.translate(button(isDown: true), bounds: bounds)
            let press = held.translatePencil(.down([sample(0.5)]), at: [place])
            #expect(press.first == .mouseButton(button: .right, isDown: false, x: 250, y: 500))
            #expect(press.count == 3)
            for event in [button(isDown: false), button(isDown: true), .pointerMove(normalizedX: 0, normalizedY: 0)] {
                #expect(held.translate(event, bounds: bounds).isEmpty)
            }
            #expect(held.translatePencil(.up([sample(0.5)]), at: [place]).count == 1)
            #expect(held.translate(.pointerMove(normalizedX: 0, normalizedY: 0), bounds: bounds)
                == [.mouseMove(x: 0, y: 0)])
        }

        @Test("Two quick taps are a double click, and a lift that fails goes out later [control:pencil-clicks]")
        func tapsCountAsClicks() async throws {
            let mac = PenLog()
            let engine = try await engine(on: mac)
            for count in [1, 2] {
                try await send(.down([sample(0.5)]), to: engine)
                try await send(.up([sample(0.5)]), to: engine)
                #expect(mac.clicks.suffix(2) == [count, count])
                mac.wait(PenLog.doubleClickInterval)
            }
            mac.wait(0.01)
            try await send(.down([sample(0.5)]), to: engine)
            try await send(.up([sample(0.5)]), to: engine)
            #expect(mac.clicks.suffix(2) == [1, 1])
            try await send(.down([sample(0.5)]), to: engine)
            mac.failNext()
            await #expect(throws: InputEngineError.self) { try await send(.up([sample(0.5)]), to: engine) }
            try await send(.leave, to: engine)
            #expect(mac.names.suffix(2) == ["up 500 0.0", "leave 500 0.0"])
        }

        @Test(
            "Random messages keep each point between near and away, with one lift for each press [control:pencil-laws]"
        )
        func randomMessagesKeepTheOrder() async throws {
            for _ in 0 ..< 60 {
                let mac = PenLog()
                let engine = try await engine(on: mac)
                for _ in 0 ..< 40 {
                    let samples = (0 ..< Int.random(in: 1 ... 3)).map { _ in sample(Double.random(in: 0 ... 1)) }
                    let input: PencilInput = switch Int.random(in: 0 ..< 7) {
                    case 0: .hover(samples[0])
                    case 1: .down(samples)
                    case 2, 3: .move(samples)
                    case 4: .up(samples)
                    case 5: .cancel
                    default: .leave
                    }
                    try await send(input, to: engine)
                }
                await engine.releaseAllInputs(reason: .disconnect)
                var place = "away"
                for name in mac.names.map({ String($0.prefix { $0 != " " }) }) {
                    place = try #require(Self.nextPlace[place]?[name], "\(name) while \(place)")
                }
                #expect(place == "away")
            }
        }

        @Test(
            "A stroke that starts beside the window draws nothing, and it can leave the window [control:pencil-window]"
        )
        func strokeStaysInTheWindow() async throws {
            let mac = PenLog()
            let engine = try await engine(on: mac, isWindow: true)
            await #expect(throws: InputEngineError.pointerOutsideSurface) {
                try await send(.down([sample(0.125), sample(0.5)]), to: engine)
            }
            try await send(.move([sample(0.5)]), to: engine)
            #expect(mac.names.isEmpty)

            try await send(.down([sample(0.5)]), to: engine)
            try await send(.move([sample(0.375), sample(0.125)]), to: engine)
            try await send(.up([sample(0.125)]), to: engine)
            try await send(.hover(sample(0.125)), to: engine)
            #expect(mac.names == ["enter 500 0.0", "down 500 0.5", "drag 250 0.5", "up 250 0.0", "leave 250 0.0"])
        }

        @Test("A hover over a covered part of the window moves nothing, and a stroke goes on [control:pencil-covered]")
        func coveredHoverMovesNothing() async throws {
            let mac = PenLog()
            let engine = try await engine(on: mac, isWindow: true)
            try await send(.hover(sample(0.5)), to: engine)
            mac.cover(true)
            for input in [PencilInput.hover(sample(0.625)), .down([sample(0.625)])] {
                await #expect(throws: InputEngineError.surfaceOccluded) { try await send(input, to: engine) }
            }
            #expect(mac.names == ["enter 500 0.0", "hover 500 0.0", "leave 500 0.0"])

            mac.cover(false)
            try await send(.down([sample(0.5)]), to: engine)
            mac.cover(true)
            try await send(.move([sample(0.625)]), to: engine)
            try await send(.up([sample(0.625)]), to: engine)
            #expect(mac.names.suffix(3) == ["down 500 0.5", "drag 750 0.5", "up 750 0.0"])
        }

        @MainActor
        private func event(_ action: PenAction, modifiers: KeyModifiers) throws -> NSEvent {
            let event = try #require(CGEventInjector.makePenEvent(source: nil, action, modifiers: modifiers))
            return try #require(NSEvent(cgEvent: event))
        }

        private func sample(_ x: Double, pressure: Double = 0.5) -> PencilSample {
            PencilSample(
                point: TouchPoint(x: Float(x), y: 0.5),
                pressure: pressure,
                altitudeAngle: .pi / 2,
                azimuthAngle: 0
            )
        }

        private func send(_ input: PencilInput, to engine: InputEngine, phase: SessionPhase = phase) async throws {
            let input = try SurfaceInput(surfaceRevision: 1, event: .device(.pencil(input)))
            try await engine.handleSurfaceInput(input, sessionID: Self.session, sessionPhase: phase)
        }

        private func window(of token: SurfaceToken) throws -> InputSurfaceGeometry {
            let whole = try SurfaceRect(x: 0, y: 0, width: 1000, height: 1000)
            let geometry = try WindowInputGeometry(
                identity: WindowIdentity(windowID: 1, ownerPID: 1, catalogRevision: 1),
                surface: token,
                windowFrameGlobalPoints: whole,
                contentInWindowPoints: whole,
                contentInVideoPixels: SurfaceRect(x: 250, y: 0, width: 500, height: 1000),
                videoSize: ViewportPixels(width: 1000, height: 1000)
            )
            return .window(geometry)
        }

        private func engine(on mac: PenLog, isWindow: Bool = false) async throws -> InputEngine {
            let engine = InputEngine(
                injector: mac,
                permissionChecker: mac,
                sessionSecurityChecker: mac,
                liveWindowChecker: mac,
                clickTiming: ClickTiming(now: { mac.time }, doubleClickInterval: { PenLog.doubleClickInterval })
            )
            await engine.activateSession(Self.session, inputEnabled: true)
            let token = try await engine.beginSurfaceChange(sessionID: Self.session, reason: .selection)
            let bounds = DisplayBounds(originX: 0, originY: 0, width: 1000, height: 1000)
            let geometry = try isWindow ? window(of: token) : .display(surface: token, id: 1, bounds: bounds)
            #expect(await engine.commitSurface(geometry, token: token))
            return engine
        }
    }

    private final class PenLog: HIDEventInjector, AccessibilityPermissionChecking, InputSessionSecurityChecking,
        LiveWindowGeometryChecking {
        private let log = Mutex<[String]>([])
        private let counts = Mutex<[Int]>([])
        private let failsNext = Mutex(false)
        private let isCovered = Mutex(false)
        private let clock = Mutex<TimeInterval>(0)

        static let doubleClickInterval: TimeInterval = 0.5

        var time: TimeInterval {
            clock.withLock { $0 }
        }

        func wait(_ seconds: TimeInterval) {
            clock.withLock { $0 += seconds }
        }

        func cover(_ isCovered: Bool) {
            self.isCovered.withLock { $0 = isCovered }
        }

        var names: [String] {
            log.withLock { $0 }
        }

        var clicks: [Int] {
            counts.withLock { $0 }
        }

        func failNext() {
            failsNext.withLock { $0 = true }
        }

        func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
            guard case let .pen(pen, _) = action else {
                return
            }
            let fails = failsNext.withLock { fails in
                defer { fails = false }
                return fails
            }
            guard !fails else {
                throw .eventCreationFailed("planned")
            }
            switch pen {
            case let .down(_, count), let .up(_, count): counts.withLock { $0.append(count) }
            case .enter, .hover, .drag, .leave: break
            }
            let (name, point) = switch pen {
            case let .enter(point): ("enter", point)
            case let .hover(point): ("hover", point)
            case let .down(point, _): ("down", point)
            case let .drag(point): ("drag", point)
            case let .up(point, _): ("up", point)
            case let .leave(point): ("leave", point)
            }
            let pressure = (point.pressure * 1000).rounded() / 1000
            log.withLock { $0.append("\(name) \(Int(point.x)) \(pressure)") }
        }

        func validateWindow(_: WindowInputGeometry, target: WindowValidationTarget) -> WindowInputValidation {
            target != .frontmostApplication && isCovered.withLock { $0 } ? .occluded : .valid
        }

        func currentPointerLocation() -> GlobalPointerPoint? {
            nil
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
    }
#endif
