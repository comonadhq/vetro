import CoreProtocol
import Synchronization
import Testing
@testable import InputEngine

@Suite("The Mac Scrolls as Far as the Phone Says", .timeLimit(.minutes(1)))
struct ExactScrollTests {
    private static let finger = [step(0.4, .active(.began))] + changes(0.66, 10) + [step(0, .active(.ended))]
    private static let coast = [step(0.3, .momentum(.began))] + changes(0.25, 20, .momentum(.changed))
        + [step(0, .momentum(.ended))]

    @Test("The steps have no phase and the sum of the phone, and an empty step posts nothing [control:host-scroll-sum]")
    func stepsKeepTheSum() async throws {
        let wheel = Self.changes(-0.25, 8, .none)
        for (steps, sum) in [(Self.finger, 7.0), (Self.finger + Self.coast, 12), (wheel, -2)] {
            let lab = await ScrollLab()
            try await lab.send(steps)
            let posted = lab.posted
            #expect(posted.map(\.deltaY).reduce(0, +) == sum)
            #expect(posted.allSatisfy { $0.phase == .none && $0.deltaY != 0 && $0.deltaY == $0.deltaY.rounded() })
        }
    }

    @Test("A new scroll starts with no rest of the last one [control:host-scroll-rest]")
    func newScrollStartsEmpty() async throws {
        let half = [Self.step(0.4, .active(.began)), Self.step(0, .active(.ended))]
        let up = [Self.step(1.5, .active(.began)), Self.step(0, .active(.ended))]
        let next = [Self.step(0.4, .active(.began)), Self.step(0.2, .active(.changed))]
        for (steps, deltas) in [(half + half, [Double]()), (up, [2]), (half + next, [1])] {
            let lab = await ScrollLab()
            try await lab.send(steps)
            #expect(lab.posted.map(\.deltaY) == deltas)
        }
    }

    @Test("On a map, each step keeps its phase, also in the coast [control:host-scroll-map]")
    func mapKeepsThePhases() async throws {
        let lab = await ScrollLab(isMap: true)
        try await lab.send([.pointerMove(normalizedX: 0.5, normalizedY: 0.25)] + Self.finger.prefix(4))
        await lab.places.waitForQuestion(1)
        #expect(lab.posted.isEmpty)
        #expect(lab.places.points == [GlobalPointerPoint(x: 50, y: 25)])

        lab.places.answer()
        await lab.waitForSteps(4)
        try await lab.send(Array(Self.finger.dropFirst(4)) + Self.coast)
        #expect(lab.posted.map(\.phase) == (Self.finger + Self.coast).map(\.scrollPhase))
        #expect(lab.posted.map(\.deltaY).reduce(0, +) == 12)
        #expect(lab.places.points.count == 1)
    }

    @Test("After the limit, a scroll keeps its way, and the next one asks again [control:host-scroll-limit]")
    func lateAnswerChangesNothing() async throws {
        let lab = await ScrollLab(isMap: true)
        try await lab.send(Array(Self.finger.prefix(4)))
        await lab.places.waitForQuestion(1)
        lab.places.endTheWait()
        await lab.waitForSteps(2)
        lab.places.answer()
        try await lab.send(Array(Self.finger.dropFirst(4)))
        #expect(lab.posted.allSatisfy { $0.phase == .none })
        #expect(lab.posted.map(\.deltaY).reduce(0, +) == 7)

        try await lab.send(Array(Self.finger.prefix(1)))
        await lab.places.waitForQuestion(2)
        lab.places.answer()
        await lab.waitForSteps(lab.posted.count + 1)
        #expect(lab.posted.last?.phase == .active(.began))
    }

    @Test("A key or a click never waits for the answer and stays behind the scroll [control:host-scroll-order]")
    func otherInputPassesAtOnce() async throws {
        let key = InputEvent.key(scancode: 6, isDown: true, modifiers: [])
        let click = InputEvent.pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
        for input in [key, click] {
            let lab = await ScrollLab(isMap: true)
            try await lab.send([Self.step(3, .active(.began)), Self.step(4, .active(.changed)), input])
            let actions = lab.recorder.actions
            #expect(actions.count == 3)
            #expect(lab.posted.map(\.deltaY) == [3, 4])
            #expect(actions.last.map { if case .scroll = $0 { true } else { false } } == false)
            await lab.places.waitForQuestion(1)
            lab.places.answer()
            try await lab.send([Self.step(5, .active(.changed))])
            #expect(lab.posted.map(\.phase) == [.none, .none, .none])
        }
    }

    @Test("A stop of the input drops the steps that wait [control:host-scroll-stop]")
    func stopDropsTheWaitingSteps() async throws {
        let lab = await ScrollLab(isMap: true)
        try await lab.send([Self.step(3, .active(.began))])
        await lab.places.waitForQuestion(1)
        await lab.engine.setInputEnabled(false)
        lab.places.answer()
        lab.places.endTheWait()
        await lab.engine.setInputEnabled(true)
        try await lab.send([Self.step(5, .active(.changed)), Self.step(6, .none)])
        #expect(lab.posted.map(\.deltaY) == [6])
    }

    @Test(
        "A stop ends the open scroll of a map one time, and a list gets no end [control:host-scroll-map-closed]",
        arguments: [
            (true, [ScrollGesturePhase.active(.began), .active(.changed), .active(.cancelled)]),
            (false, [.none, .none])
        ]
    )
    func stopEndsTheScrollOfAMap(isMap: Bool, phases: [ScrollGesturePhase]) async throws {
        let lab = await ScrollLab(isMap: isMap)
        try await lab.send([Self.step(3, .active(.began))])
        await lab.places.waitForQuestion(1)
        lab.places.answer()
        await lab.waitForSteps(1)
        try await lab.send([Self.step(4, .active(.changed))])
        for _ in 0 ..< 2 {
            await lab.engine.setInputEnabled(false)
        }
        #expect(lab.posted.map(\.phase) == phases)
    }

    @Test(
        "A lock or a password field in the wait lets no step through [control:host-scroll-lock]",
        arguments: [true, false]
    )
    func blockInTheWaitPostsNothing(isLock: Bool) async throws {
        let lab = await ScrollLab(isMap: true)
        try await lab.send([Self.step(3, .active(.began))])
        await lab.places.waitForQuestion(1)
        lab.security.block(isLock: isLock)
        lab.places.answer()
        while await lab.engine.isScrollUndecided {
            await Task.yield()
        }
        #expect(lab.posted.isEmpty)
    }

    @Test("The answer for one scroll never decides the next one [control:host-scroll-number]")
    func answerBelongsToItsScroll() {
        let first = ScrollInjection(deltaX: 0, deltaY: 3, isPrecise: true, phase: .active(.began))
        let next = ScrollInjection(deltaX: 0, deltaY: 5, isPrecise: true, phase: .active(.began))
        var gate = ScrollGate()
        #expect(gate.take(first, asks: true).isEmpty)
        #expect(gate.take(next, asks: true) == [ScrollInjection(deltaX: 0, deltaY: 3, isPrecise: true)])
        #expect(gate.decide(1, isMap: false).isEmpty)
        #expect(gate.decide(2, isMap: true) == [next])
        #expect(gate.decide(2, isMap: false).isEmpty)
    }

    private static func step(_ delta: Float, _ phase: ScrollGesturePhase) -> InputEvent {
        .scroll(deltaX: 0, deltaY: delta, isPrecise: true, phase: phase)
    }

    private static func changes(
        _ delta: Float, _ count: Int, _ phase: ScrollGesturePhase = .active(.changed)
    ) -> [InputEvent] {
        (0 ..< count).map { _ in step(delta, phase) }
    }
}

private extension InputEvent {
    var scrollPhase: ScrollGesturePhase? {
        if case let .scroll(_, _, _, phase) = self { phase } else { nil }
    }
}

private extension InputEngine {
    var isScrollUndecided: Bool {
        scrollGate.isUndecided
    }
}

private struct ScrollLab {
    let recorder = Recorder()
    let security = SecurityDesk()
    let places = Places()
    let engine: InputEngine

    var posted: [ScrollInjection] {
        recorder.actions.compactMap { if case let .scroll(scroll) = $0 { scroll } else { nil } }
    }

    init(isMap: Bool? = nil) async {
        let places = places
        engine = InputEngine(
            injector: recorder,
            permissionChecker: Trusted(),
            sessionSecurityChecker: security,
            displayBounds: DisplayBounds(originX: 0, originY: 0, width: 100, height: 100),
            scrollPlaces: isMap.map { isMap in
                ScrollPlaces(
                    isMap: { point in
                        await places.ask(point)
                        return isMap
                    },
                    waitLimit: { await places.waitLimit() }
                )
            }
        )
        await engine.setInputEnabled(true)
    }

    func send(_ events: [InputEvent]) async throws {
        for event in events {
            try await engine.handleInput(
                event, sessionPhase: .active(peerID: "iPad", inputEnabled: true, activeDisplayID: 1)
            )
        }
    }

    func waitForSteps(_ count: Int) async {
        while posted.count < count {
            await Task.yield()
        }
    }
}

private final class Places: Sendable {
    private struct State {
        var points: [GlobalPointerPoint] = []
        var answers = 0
        var ends = 0
        var waits = 0
    }

    private let state = Mutex(State())

    var points: [GlobalPointerPoint] {
        state.withLock { $0.points }
    }

    func answer() {
        state.withLock { $0.answers += 1 }
    }

    func endTheWait() {
        state.withLock { $0.ends += 1 }
    }

    func ask(_ point: GlobalPointerPoint) async {
        let number = state.withLock { state in
            state.points.append(point)
            return state.points.count
        }
        while state.withLock({ $0.answers < number }) {
            await Task.yield()
        }
    }

    func waitLimit() async {
        let number = state.withLock { state in
            state.waits += 1
            return state.waits
        }
        while state.withLock({ $0.ends < number }), !Task.isCancelled {
            await Task.yield()
        }
    }

    func waitForQuestion(_ number: Int) async {
        while points.count < number {
            await Task.yield()
        }
    }
}

private final class SecurityDesk: InputSessionSecurityChecking {
    private let state = Mutex((isLocked: false, isSecure: false))

    func block(isLock: Bool) {
        state.withLock { $0 = (isLock, !isLock) }
    }

    func isScreenLocked() -> Bool {
        state.withLock { $0.isLocked }
    }

    func isSecureEventInputEnabled() -> Bool {
        state.withLock { $0.isSecure }
    }
}

private struct Trusted: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        true
    }
}

private final class Recorder: HIDEventInjector, Sendable {
    private let state = Mutex<[InjectedHIDAction]>([])

    var actions: [InjectedHIDAction] {
        state.withLock { $0 }
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        state.withLock { $0.append(action) }
    }
}
