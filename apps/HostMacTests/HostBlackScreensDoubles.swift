import CapturePipeline
import CoreProtocol
import Foundation
import Synchronization
import Testing
import VirtualDisplayRuntime
@testable import VetroHost

@MainActor
struct BlackScreensRig {
    let harness: BiometricUnlockTestHarness
    let helper: FakeBlackScreens
    let person: FakeLocalEvents
    let hiddenProcess: HiddenProcess
    let screen: FakeOwnScreen

    static func start(
        startsBlack: Bool = true,
        isViewOnly: Bool = false,
        hasScreen: Bool = true,
        phoneFeatures: ProtocolFeatureSet = .v1Baseline,
        sleepObserver: any HostSystemSleepObserving = InertSystemSleepObserver(),
        prepare: (Self) async -> Void = { _ in }
    ) async throws -> Self {
        let (helper, person, screen) = (FakeBlackScreens(), FakeLocalEvents(), FakeOwnScreen())
        screen.isConnected = hasScreen
        let services = HostBlackScreensServices(holding: helper, monitor: person) { screen.isConnected }
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [1, 2].map {
                DisplayDescriptor(id: $0, name: "Display \($0)", width: 640, height: 360, scaleFactor: 2)
            },
            sendHello: false,
            sleepObserver: sleepObserver,
            blackScreens: services
        )
        let rig = Self(
            harness: harness,
            helper: helper,
            person: person,
            hiddenProcess: services.hiddenProcess,
            screen: screen
        )
        harness.controller.setStartsWithBlackScreens(startsBlack)
        if isViewOnly {
            await harness.controller.setViewOnly(true)
        }
        await prepare(rig)
        try await harness.send(.hello(HelloPayload(
            deviceName: "Owner iPhone",
            supportsHEVC: true,
            features: phoneFeatures
        )))
        _ = try await harness.awaitNextSurfaceOutcome()
        return rig
    }

    static func startBlack(
        sleepObserver: any HostSystemSleepObserving = InertSystemSleepObserver()
    ) async throws -> Self {
        let rig = try await start(sleepObserver: sleepObserver)
        #expect(try await rig.nextMessage() == .state(isOn: true))
        #expect(rig.helper.log == ["start 0", "show"])
        return rig
    }

    func stop() {
        Task { await harness.stop() }
    }

    func nextMessage() async throws -> BlackScreensMessage {
        try await harness.awaitMessage { message in
            if case let .blackScreens(message) = message { message } else { nil }
        }
    }

    func set(isOn: Bool) async throws -> (request: UUID, answer: BlackScreensMessage) {
        let request = UUID()
        try await harness.send(.blackScreens(.set(requestID: request, isOn: isOn)))
        return try await (request, nextMessage())
    }

    func messagesUntilPong() async throws -> [BlackScreensMessage] {
        try await harness.send(.ping(timestampMs: 9))
        var found: [BlackScreensMessage] = []
        while true {
            let message = try await harness.nextControlMessage()
            if case let .blackScreens(message) = message {
                found.append(message)
            }
            if message == .pong(timestampMs: 9) {
                return found
            }
        }
    }
}

@MainActor
final class FakeOwnScreen {
    var isConnected = true
}

@MainActor
final class FakeLocalEvents: LocalEventMonitoring {
    var isRefusing = false
    private(set) var isWatching = false
    private var onEvent: ((LocalMacEvent) -> Void)?

    func start(_ onEvent: @escaping @MainActor (LocalMacEvent) -> Void) -> Bool {
        guard !isRefusing else {
            return false
        }
        isWatching = true
        self.onEvent = onEvent
        return true
    }

    func stop() {
        isWatching = false
        onEvent = nil
    }

    func send(_ kind: LocalMacEvent.Kind, from processID: Int64 = 0, at seconds: Double = 1) {
        onEvent?(LocalMacEvent(kind: kind, sourceProcessID: processID, seconds: seconds))
    }
}

final class FakeBlackScreens: BlackScreensHolding {
    private struct State {
        var log: [String] = []
        var holds: [FakeBlackScreensHold] = []
        var refusesNextStart = false
        var refusesNextShow = false
        var endsSlowly = false
    }

    let startGate = UnlockAsyncTestGate()
    private let state = Mutex(State())

    var log: [String] {
        state.withLock(\.log)
    }

    var lastHold: FakeBlackScreensHold? {
        state.withLock(\.holds.last)
    }

    func refuseNextStart() {
        state.withLock { $0.refusesNextStart = true }
    }

    func refuseNextShow() {
        state.withLock { $0.refusesNextShow = true }
    }

    func endSlowly() {
        state.withLock { $0.endsSlowly = true }
    }

    func start(leavingOut displayID: UInt32?) async -> (any BlackScreensHold)? {
        add("start \(displayID ?? 0)")
        await startGate.pauseIfArmed()
        return state.withLock { state in
            guard !state.refusesNextStart else {
                state.refusesNextStart = false
                return nil
            }
            let hold = FakeBlackScreensHold(
                processID: Int32(5000 + state.holds.count),
                canShow: !state.refusesNextShow,
                endsSlowly: state.endsSlowly
            ) { [weak self] in self?.add($0) }
            state.refusesNextShow = false
            state.holds.append(hold)
            return hold
        }
    }

    private func add(_ entry: String) {
        state.withLock { $0.log.append(entry) }
    }
}

final class FakeBlackScreensHold: BlackScreensHold {
    let processID: Int32
    private let canShow: Bool
    private let endsSlowly: Bool
    private let add: @Sendable (String) -> Void
    private let gone: Task<Void, Never>
    private let goes: AsyncStream<Void>.Continuation

    init(processID: Int32, canShow: Bool, endsSlowly: Bool, add: @escaping @Sendable (String) -> Void) {
        self.processID = processID
        self.canShow = canShow
        self.endsSlowly = endsSlowly
        self.add = add
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        goes = continuation
        gone = Task {
            for await _ in stream {}
        }
    }

    func show() -> Bool {
        add("show")
        return canShow
    }

    func leaveOut(_ displayID: UInt32?) {
        add("leave out \(displayID ?? 0)")
    }

    func end() {
        add("end")
        if !endsSlowly {
            goes.finish()
        }
    }

    func waitUntilGone() async {
        await gone.value
    }

    func crash() {
        goes.finish()
    }
}
