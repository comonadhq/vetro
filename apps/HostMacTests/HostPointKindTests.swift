import ApplicationServices
import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import NetworkAdapters
@testable import VetroHost

@Suite("The Mac Says What Is Under the Finger", .timeLimit(.minutes(1)))
@MainActor
struct HostPointKindTests {
    @Test("The answer has the number and one kind [control:host-kind-answer]")
    func answerHasTheKind() async throws {
        let mac = try await PointMac.start()
        defer { Task { await mac.harness.stop() } }
        #expect(try await mac.ask(number: 2) == [2: .movable])
        #expect(mac.points.places == [CGPoint(x: 960, y: 270)])
        #expect(try await mac.ask(number: 4, surface: mac.surface + 1).isEmpty)
        #expect(mac.points.places.count == 1)
    }

    @Test("A blocked Mac reads and answers nothing, also when the block starts late [control:host-kind-blocked]")
    func blockedMacAnswersNothing() async throws {
        let mac = try await PointMac.start()
        defer { Task { await mac.harness.stop() } }
        let power = mac.harness.powerPort
        let controller = mac.harness.controller

        for startsDuringTheRead in [false, true] {
            for block in Block.allCases {
                let reads = mac.points.places.count + (startsDuringTheRead ? 1 : 0)
                if startsDuringTheRead {
                    mac.points.holdNextRead()
                    try await mac.send(number: 6)
                    await mac.points.waitForTheRead()
                    await block.start(on: mac.harness)
                    mac.points.release()
                } else {
                    await block.start(on: mac.harness)
                    try await mac.send(number: 6)
                }
                #expect(try await mac.answers().isEmpty, "\(block) \(startsDuringTheRead)")
                #expect(mac.points.places.count == reads, "\(block) \(startsDuringTheRead)")
                power.setScreenLocked(false)
                power.setSecureEventInputEnabled(false)
                await controller.setViewOnly(false)
                controller.surfaceState.isCaptureSuppressedByUserStop = false
            }
        }
        #expect(try await mac.ask(number: 8) == [8: .movable])
    }

    @Test(
        "A block at the moment of the send ends no Session and tells no kind [control:host-kind-late-block]",
        arguments: [Block.locked, .password, .stopped]
    )
    private func lateBlockKeepsTheSession(block: Block) async throws {
        let mac = try await PointMac.start()
        defer { Task { await mac.harness.stop() } }
        let controller = mac.harness.controller
        let session = try #require(controller.activeSessionID)
        let host = try #require(controller.sessionArbiter)
        #expect(try await mac.answers().isEmpty)
        let (harness, points) = (mac.harness, mac.points)
        await host.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            if !points.places.isEmpty {
                await block.start(on: harness)
            }
            try await proceed()
        }
        try await mac.send(number: 2)
        #expect(try await mac.answer(to: 2) == .unknown)
        #expect(controller.activeSessionID == session)
    }

    @Test("A slow app stops no input, and only the newest question counts [control:host-kind-slow]")
    func slowAppStopsNothing() async throws {
        let mac = try await PointMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.points.holdNextRead()
        try await mac.send(number: 2)
        await mac.points.waitForTheRead()
        try await mac.send(number: 4)
        try await mac.movePointer()
        #expect(try await mac.answers(settles: false).isEmpty)
        #expect(mac.harness.injector.recordedActions() == [.mouseMove(x: 960, y: 270, modifiers: [])])
        mac.points.release()
        #expect(try await mac.answers() == [4: .movable])
    }

    @Test("On a full connection, only the newest question waits [control:host-kind-one-waits]")
    func fullConnectionKeepsOneQuestion() async throws {
        let mac = try await PointMac.start()
        defer { Task { await mac.harness.stop() } }
        let controller = mac.harness.controller
        let session = try #require(controller.activeSessionID)
        let host = try #require(controller.sessionArbiter)
        let fullConnection = HostBoundedPauseGate()
        await host.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            await fullConnection.pauseOnce()
            try await proceed()
        }

        try await fullConnection.releasingOnExit {
            try await mac.harness.send(.ping(timestampMs: 0))
            #expect(await fullConnection.waitUntilEntered(timeout: .seconds(20)))
            for number in stride(from: UInt32(2), through: 20, by: 2) {
                let question = try PointQuestion(
                    number: number, surfaceRevision: mac.surface, normalizedX: 0.5, normalizedY: 0.25
                )
                _ = await controller.handleTouchControlMessage(
                    .touch(.kindQuestion(question)),
                    sessionID: session,
                    on: host
                )
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        let answers = try await mac.answers()
        #expect(answers[20] == .movable)
        #expect(answers.count <= 2)
    }

    @Test("A page that is not ready gets a second answer with the same number [control:host-kind-ready]")
    func pageGetsASecondAnswer() async throws {
        let mac = try await PointMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.points.missNextReads(3)
        try await mac.send(number: 2)
        #expect(try await mac.answer(to: 2) == .unknown)
        #expect(try await mac.answer(to: 2) == .movable)
        #expect(try await mac.answers().isEmpty)
        #expect(mac.points.places.count == 4)
    }

    @Test("A new surface during the read stops the answer [control:host-kind-surface]")
    func newSurfaceStopsTheAnswer() async throws {
        let mac = try await PointMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.points.holdNextRead()
        try await mac.send(number: 2)
        await mac.points.waitForTheRead()
        try await mac.harness.send(.selectDisplay(requestID: UUID(), displayID: 2))
        let surface = try await mac.harness.awaitNextSurfaceOutcome().surfaceRevision
        #expect(surface > mac.surface)
        mac.points.release()
        #expect(try await mac.answers().isEmpty)
        #expect(try await mac.ask(number: 4, surface: surface) == [4: .movable])
    }

    private enum Block: CaseIterable {
        case locked, password, viewOnly, stopped

        @MainActor
        func start(on harness: BiometricUnlockTestHarness) async {
            switch self {
            case .locked: harness.powerPort.setScreenLocked(true)
            case .password: harness.powerPort.setSecureEventInputEnabled(true)
            case .viewOnly: await harness.controller.setViewOnly(true)
            case .stopped: harness.controller.surfaceState.isCaptureSuppressedByUserStop = true
            }
        }
    }
}

@MainActor
private struct PointMac {
    let harness: BiometricUnlockTestHarness
    let points: FakePointPort
    let surface: UInt64

    static func start() async throws -> Self {
        let points = FakePointPort()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [1, 2].map {
                DisplayDescriptor(id: $0, name: "Display \($0)", width: 640, height: 360, scaleFactor: 2)
            },
            productivityServices: HostProductivityServices(pointPort: points)
        )
        let surface = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        return Self(harness: harness, points: points, surface: surface)
    }

    func ask(number: UInt32, surface: UInt64? = nil) async throws -> [UInt32: PointKind] {
        try await send(number: number, surface: surface)
        return try await answers()
    }

    func send(number: UInt32, surface: UInt64? = nil) async throws {
        try await harness.send(.touch(.kindQuestion(PointQuestion(
            number: number, surfaceRevision: surface ?? self.surface, normalizedX: 0.5, normalizedY: 0.25
        ))))
    }

    func movePointer() async throws {
        let move = InputEvent.pointerMove(normalizedX: 0.5, normalizedY: 0.25)
        let input = try SurfaceInput(surfaceRevision: surface, event: move).encode()
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: input))
    }

    func answer(to number: UInt32) async throws -> PointKind {
        try await harness.awaitMessage { message in
            if case .touch(.kindAnswer(number, let kind)) = message { kind } else { nil }
        }
    }

    func answers(settles: Bool = true) async throws -> [UInt32: PointKind] {
        try await harness.send(.ping(timestampMs: 1))
        var found: [UInt32: PointKind] = [:]
        _ = try await harness.awaitMessage { message -> Bool? in
            if case let .touch(.kindAnswer(number, kind)) = message {
                found[number] = kind
            }
            return message == .pong(timestampMs: 1) ? true : nil
        }
        guard settles else {
            return found
        }
        try await waitUntilMain(timeout: .seconds(20)) { !harness.controller.productivity.pointKindWork.isRunning }
        return try await found.merging(answers(settles: false)) { $1 }
    }
}

private final class FakePointPort: PointElementPort {
    private let state = Mutex(State())
    private let gate = DispatchSemaphore(value: 0)

    let now = ContinuousClock.now

    private struct State {
        var places: [CGPoint] = []
        var isHeld = false
        var isReading = false
        var missingReads = 0
    }

    func rest() async {}

    func missNextReads(_ count: Int) {
        state.withLock { $0.missingReads = count }
    }

    var places: [CGPoint] {
        state.withLock { $0.places }
    }

    func holdNextRead() {
        state.withLock { $0.isHeld = true }
    }

    func waitForTheRead() async {
        while !state.withLock({ $0.isReading }) {
            await Task.yield()
        }
    }

    func release() {
        gate.signal()
    }

    func element(at point: CGPoint, owner _: Int32?) throws(AccessibilityFailure) -> AccessibilityElement? {
        let isHeld = state.withLock { state in
            state.places.append(point)
            state.isReading = state.isHeld
            defer { state.isHeld = false }
            return state.isHeld
        }
        if isHeld {
            gate.wait()
            state.withLock { $0.isReading = false }
        }
        return AccessibilityElement(AXUIElementCreateSystemWide())
    }

    func foundPoint(_: AccessibilityElement, at _: CGPoint) throws(AccessibilityFailure) -> FoundPoint {
        let isMissing = state.withLock { state in
            defer { state.missingReads = max(0, state.missingReads - 1) }
            return state.missingReads > 0
        }
        guard !isMissing else {
            throw .gone
        }
        return FoundPoint(part: PointPart(role: "AXSlider"), processID: 1)
    }
}
