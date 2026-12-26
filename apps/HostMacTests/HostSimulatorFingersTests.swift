import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Simulator Fingers on the Mac", .timeLimit(.minutes(1)))
@MainActor
struct HostSimulatorFingersTests {
    @Test("The phone learns each change of the Simulator one time, and an older phone nothing [control:host-sim-state]")
    func phoneLearnsTheState() async throws {
        let mac = try await SimulatorMac.start()
        defer { Task { await mac.harness.stop() } }
        #expect(try await mac.nextState() == .notInFront)
        for (front, state) in [
            (SimulatorInFront.ready(optionStaysDown: false), SimulatorState.ready),
            (.needsNewerXcode, .needsNewerXcode),
            (.none, .notInFront)
        ] {
            mac.activate(front)
            #expect(try await mac.nextState() == state)
        }
        let editor = try FrontmostAppBundleID("com.example.editor")
        mac.observer.activate(bundleID: editor.value)
        _ = try await mac.harness.awaitMessage { $0 == .frontmostApp(editor) ? true : nil }
        try await mac.harness.send(.ping(timestampMs: 2))
        try await mac.harness.awaitPong(timestampMs: 2)
        #expect(mac.sentStates() == [.notInFront, .ready, .needsNewerXcode, .notInFront])

        let older = try await SimulatorMac.start(features: .v1Baseline.subtracting(.simulatorFingers))
        defer { Task { await older.harness.stop() } }
        older.activate(.ready(optionStaysDown: false))
        try await older.harness.send(.ping(timestampMs: 3))
        try await older.harness.awaitPong(timestampMs: 3)
        #expect(older.sentStates().isEmpty)
    }

    @Test(
        "A phone that comes back learns the state of the Simulator again [control:host-sim-return]",
        arguments: [SimulatorInFront.none, .ready(optionStaysDown: false)]
    )
    func returnedPhoneLearnsTheState(front: SimulatorInFront) async throws {
        let mac = try await SimulatorMac.start()
        defer { Task { await mac.harness.stop() } }
        #expect(try await mac.nextState() == .notInFront)
        mac.activate(.ready(optionStaysDown: false))
        #expect(try await mac.nextState() == .ready)
        try await mac.harness.send(.clientActivity(.background))
        try await mac.harness.send(.ping(timestampMs: 4))
        try await mac.harness.awaitPong(timestampMs: 4)
        mac.activate(front)
        try await mac.harness.send(.clientActivity(.foreground))
        try await mac.harness.send(.ping(timestampMs: 5))
        try await mac.harness.awaitPong(timestampMs: 5)
        #expect(mac.sentStates() == [.notInFront, .ready, front.state])
    }

    @Test("After an update of Xcode at the same place, the Mac reads the new version [control:host-sim-version]")
    func updatedXcodeHasANewVersion() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "Device Hub \(UUID().uuidString).app")
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        let versions = RunningAppVersion()
        let older = RunningAppID(processID: 7, launchDate: Date(timeIntervalSince1970: 1))
        let newer = RunningAppID(processID: 7, launchDate: Date(timeIntervalSince1970: 2))
        #expect(versions.version(of: older, at: app) == nil)
        for (process, version, isRead) in [(newer, "27.2", true), (newer, "27.3", false), (older, "27.3", true)] {
            let info = NSDictionary(dictionary: ["CFBundleShortVersionString": version])
            try info.write(to: contents.appending(path: "Info.plist"))
            #expect((versions.version(of: process, at: app) == version) == isRead)
        }
    }

    @Test("When the Mac lifts a held key by itself, the phone learns it one time [control:host-own-lift]")
    func ownLiftReachesThePhone() async throws {
        let mac = try await SimulatorMac.start()
        defer { Task { await mac.harness.stop() } }
        let shift = InputEvent.key(scancode: 0x38, isDown: true, modifiers: [.shift])
        let input = try SurfaceInput(surfaceRevision: mac.revision, event: shift)
        try await mac.harness.client.sendFrame(WireFrame(channel: .input, payload: input.encode()))
        let point = TouchPoint(x: 0.5, y: 0.5)
        for _ in 0 ..< 2 {
            try await mac.send(SimulatorFingers(first: point, second: point))
        }
        if mac.messagesOfALift() == 0 {
            _ = try await mac.harness.awaitMessage { $0 == .device(.letGo) ? true : nil }
        }
        try await mac.harness.send(.ping(timestampMs: 8))
        try await mac.harness.awaitPong(timestampMs: 8)
        #expect(mac.messagesOfALift() == 1)
        #expect(await !mac.harness.controller.inputEngine.hasHeldInputs)
    }

    @Test("Two fingers reach the Simulator, and a lock lifts them [control:host-sim-lock]")
    func lockLiftsTheFingers() async throws {
        let mac = try await SimulatorMac.start()
        defer { Task { await mac.harness.stop() } }
        #expect(try await mac.nextState() == .notInFront)
        mac.activate(.ready(optionStaysDown: false))
        #expect(try await mac.nextState() == .ready)
        let pair = SimulatorFingers(first: TouchPoint(x: 0.25, y: 0.5), second: TouchPoint(x: 0.75, y: 0.5))
        try await mac.send(pair)
        #expect(mac.buttons() == [true])

        mac.harness.powerPort.setScreenLocked(true)
        try await mac.send(pair)
        #expect(mac.buttons() == [true, false])
    }
}

private final class FakeSimulator: SimulatorFinding {
    private let front = Mutex(SimulatorInFront.none)

    func set(_ next: SimulatorInFront) {
        front.withLock { $0 = next }
    }

    func inFront() -> SimulatorInFront {
        front.withLock { $0 }
    }

    func screen(at _: GlobalPointerPoint) -> SimulatedScreenAnswer {
        .noAnswer
    }
}

@MainActor
private struct SimulatorMac {
    let harness: BiometricUnlockTestHarness
    let simulator: FakeSimulator
    let observer: FakeFrontmostAppObserver
    let revision: UInt64

    static func start(features: ProtocolFeatureSet = .v1Baseline) async throws -> Self {
        let simulator = FakeSimulator()
        let observer = FakeFrontmostAppObserver(initialBundleID: "com.apple.finder")
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer, simulator: simulator)
        )
        try await harness.send(.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features)))
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        try await harness.send(.clientActivity(.foreground))
        return Self(harness: harness, simulator: simulator, observer: observer, revision: revision)
    }

    func activate(_ front: SimulatorInFront) {
        simulator.set(front)
        observer.activate(bundleID: "com.example.\(front.state)")
    }

    func nextState() async throws -> SimulatorState {
        try await harness.awaitMessage { message in
            if case let .device(.simulatorState(state)) = message { state } else { nil }
        }
    }

    func messagesOfALift() -> Int {
        harness.capturedWirePayloads().count { (try? ControlMessage.decode($0)) == .device(.letGo) }
    }

    func sentStates() -> [SimulatorState] {
        harness.capturedWirePayloads().compactMap {
            if case let .device(.simulatorState(state)) = try? ControlMessage.decode($0) { state } else { nil }
        }
    }

    func send(_ fingers: SimulatorFingers) async throws {
        let input = try SurfaceInput(surfaceRevision: revision, event: .device(.simulatorFingers(fingers)))
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: input.encode()))
        try await harness.send(.ping(timestampMs: 2))
        try await harness.awaitPong(timestampMs: 2)
    }

    func buttons() -> [Bool] {
        harness.injector.recordedActions().compactMap {
            if case let .mouseButton(click) = $0 { click.isDown } else { nil }
        }
    }
}
