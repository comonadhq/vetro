import CapturePipeline
import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import VirtualDisplayRuntime
@testable import VetroHost

@Suite("Only This Display on the Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostOnlyThisDisplayTests {
    enum End: String, CaseIterable, Sendable {
        case lostConnection
        case removedDevice
        case sleepOfTheMac
        case stopOfTheSharing
        case quit
        case vetroDisplayOff
        case functionOff
        case stopAtTheMac

        var releasesTheDisplay: Bool {
            self != .functionOff && self != .stopAtTheMac
        }
    }

    @Test("Each end gives the Mac screens back first [control:host-only-display-ends]", arguments: End.allCases)
    func eachEndGivesTheScreensBack(end: End) async throws {
        let sleep = ScriptedSystemSleep()
        let rig = try await OnlyDisplayRig.start(sleepObserver: sleep)
        let harness = rig.harness
        defer { Task { await harness.stop() } }
        _ = try await rig.turnOn()

        switch end {
        case .lostConnection: await harness.client.close()
        case .removedDevice:
            try await harness.controller.revokePeer(#require(harness.controller.peerStore.loadPeers().first))
        case .sleepOfTheMac: await sleep.macWillSleep()
        case .stopOfTheSharing: await harness.controller.stopHosting()
        case .quit: await harness.controller.shutdownForTermination()
        case .vetroDisplayOff: try await harness.send(.configureVirtualDisplay(requestID: UUID(), request: nil))
        case .functionOff: try await harness.send(.setOnlyThisDisplay(requestID: UUID(), isOn: false))
        case .stopAtTheMac: await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        }

        let calls = ["create", "hold", "let go"] + (end.releasesTheDisplay ? ["release"] : [])
        try await waitUntilMain { rig.log.entries.count >= calls.count }
        #expect(rig.log.entries == calls)
        #expect(await !rig.driver.isOn)
    }

    @Test("On moves the picture to the Vetro Display and tells the phone first [control:host-only-display-on]")
    func onStartsThePictureAgain() async throws {
        let rig = try await OnlyDisplayRig.start()
        defer { Task { await rig.harness.stop() } }
        let startsBefore = await rig.harness.captureSource.startCallCount()

        let answer = try await rig.turnOn()

        #expect(answer.states == [true])
        #expect(answer.outcome.rejection == nil)
        #expect(answer.outcome.surface.displayID == rig.displayID)
        #expect(await rig.harness.captureSource.startCallCount() == startsBefore + 1)
    }

    @Test("A Mac that keeps its screens says so, and nothing stays on [control:host-only-display-refused]")
    func refusedHoldSaysSo() async throws {
        let rig = try await OnlyDisplayRig.start()
        defer { Task { await rig.harness.stop() } }
        await rig.screens.refuseNextHold()

        let answer = try await rig.turnOn()

        #expect(answer.states == [false])
        #expect(answer.outcome.rejection == .modeApplyRejected)
        #expect(answer.outcome.surface.displayID == rig.displayID)
        #expect(await !rig.driver.isOn)
    }

    @Test("View-Only refuses On and still permits Off [control:host-only-display-view-only]")
    func viewOnlyPermitsOnlyOff() async throws {
        let rig = try await OnlyDisplayRig.start()
        defer { Task { await rig.harness.stop() } }
        _ = try await rig.turnOn()
        await rig.harness.controller.setViewOnly(true)

        _ = try await rig.set(isOn: false)
        let on = try await rig.set(isOn: true)

        #expect(on.outcome.rejection == .viewOnlyBlocked)
        #expect(rig.log.entries == ["create", "hold", "let go"])
    }

    @Test("View-Only during the start gives the screens back [control:host-only-display-late-view-only]")
    func viewOnlyDuringTheStartWins() async throws {
        let rig = try await OnlyDisplayRig.start()
        defer { Task { await rig.harness.stop() } }
        await rig.screens.holdNextStart()
        let request = UUID()
        try await rig.harness.send(.setOnlyThisDisplay(requestID: request, isOn: true))
        await rig.screens.waitUntilStarting()
        await rig.harness.controller.setViewOnly(true)
        await rig.screens.finishHeldStart()

        #expect(try await rig.harness.answer(to: request).rejection == .viewOnlyBlocked)
        #expect(rig.log.entries == ["create", "hold", "let go"])
        #expect(await !rig.driver.isOn)
    }

    @Test("A stop at the Mac during the start gives the cause of the stop [control:host-only-display-late-stop]")
    func stopDuringTheStartGivesItsCause() async throws {
        let rig = try await OnlyDisplayRig.start()
        defer { Task { await rig.harness.stop() } }
        await rig.screens.holdNextStart()
        let request = UUID()
        try await rig.harness.send(.setOnlyThisDisplay(requestID: request, isOn: true))
        await rig.screens.waitUntilStarting()
        await rig.harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { rig.log.entries.last == "let go" }
        await rig.screens.finishHeldStart()

        #expect(try await rig.harness.answer(to: request).rejection == .captureFailed)
        #expect(await !rig.driver.isOn)
    }

    @Test("A mirror that ends by itself turns the switch of the phone off [control:host-only-display-own-end]")
    func mirrorThatEndsTellsThePhone() async throws {
        let rig = try await OnlyDisplayRig.start()
        defer { Task { await rig.harness.stop() } }
        _ = try await rig.turnOn()

        await rig.screens.endByItself()

        let state = try await rig.harness.awaitMessage { message in
            if case let .onlyThisDisplayState(isOn) = message { isOn } else { nil }
        }
        #expect(state == false)
    }

    @Test("Only the saved key of the owner turns the function on [control:host-only-display-gate]")
    func onlyTheKeyTurnsTheFunctionOn() throws {
        let suite = "vetro.tests.only-this-display.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let helper = URL(filePath: "/usr/bin/true")

        let withNoKey = HostAppBootstrap.makeOnlyThisDisplay(defaults: defaults, helperURL: helper)
        defaults.set(true, forKey: HostAppBootstrap.onlyThisDisplayKey)
        let withTheKey = HostAppBootstrap.makeOnlyThisDisplay(defaults: defaults, helperURL: helper)
        let withNoHelper = HostAppBootstrap.makeOnlyThisDisplay(defaults: defaults, helperURL: nil)

        #expect([withNoKey == nil, withTheKey == nil, withNoHelper == nil] == [true, false, true])
    }

    @Test("With the function off, the Mac offers nothing, and an older phone gets no message [control:host-only-off]")
    func functionOffOffersNothing() async throws {
        let plain = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await plain.stop() } }
        let offered = try await plain.awaitMessage { message in
            if case let .welcome(welcome) = message { welcome.features } else { nil }
        }

        let rig = try await OnlyDisplayRig.start(phoneFeatures: .v1Baseline.subtracting(.onlyThisDisplay))
        defer { Task { await rig.harness.stop() } }
        #expect(await rig.driver.turnOn(displayID: rig.displayID) {})
        try await rig.harness.send(.configureVirtualDisplay(requestID: UUID(), request: nil))
        try await waitUntilMain { rig.log.entries.last == "release" }
        try await rig.harness.send(.ping(timestampMs: 9))
        var states = 0
        while true {
            let message = try await rig.harness.nextControlMessage()
            if case .onlyThisDisplayState = message { states += 1 }
            if message == .pong(timestampMs: 9) { break }
        }

        #expect(!offered.contains(.onlyThisDisplay))
        #expect(states == 0)
    }
}

@MainActor
private struct OnlyDisplayRig {
    let harness: BiometricUnlockTestHarness
    let driver: OnlyThisDisplayDriver
    let screens: LoggedMacScreens
    let log: DisplayCallLog
    let displayID: UInt32

    static func start(
        phoneFeatures: ProtocolFeatureSet = .v1Baseline,
        sleepObserver: any HostSystemSleepObserving = InertSystemSleepObserver()
    ) async throws -> OnlyDisplayRig {
        let log = DisplayCallLog()
        let screens = LoggedMacScreens(log: log)
        let displays = LoggedDisplayDriver(log: log)
        let driver = OnlyThisDisplayDriver(base: displays, screens: screens)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false,
            sleepObserver: sleepObserver,
            onlyThisDisplay: driver
        )
        await displays.show(on: harness.captureSource)
        try await harness.send(.hello(HelloPayload(
            deviceName: "Owner iPhone",
            supportsHEVC: true,
            features: phoneFeatures
        )))
        _ = try await harness.awaitNextSurfaceOutcome()
        let request = try VirtualDisplayRequest(
            viewport: ViewportPixels(width: 1200, height: 2600),
            aspect: .viewport
        )
        let outcome = try await harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: request) }
        return try OnlyDisplayRig(
            harness: harness,
            driver: driver,
            screens: screens,
            log: log,
            displayID: #require(outcome.surface.displayID)
        )
    }

    func turnOn() async throws -> (states: [Bool], outcome: SurfaceOutcome) {
        try await set(isOn: true)
    }

    func set(isOn: Bool) async throws -> (states: [Bool], outcome: SurfaceOutcome) {
        let request = UUID()
        try await harness.send(.setOnlyThisDisplay(requestID: request, isOn: isOn))
        var states: [Bool] = []
        while true {
            switch try await harness.nextControlMessage() {
            case let .onlyThisDisplayState(isOn): states.append(isOn)
            case let .surfaceChanged(outcome) where outcome.requestID == request: return (states, outcome)
            default: continue
            }
        }
    }
}

private extension SurfaceDescriptor {
    var displayID: UInt32? {
        if case let .display(info) = self { info.displayID } else { nil }
    }
}

private final class DisplayCallLog: Sendable {
    private let calls = Mutex<[String]>([])

    var entries: [String] {
        calls.withLock(\.self)
    }

    func add(_ entry: String) {
        calls.withLock { $0.append(entry) }
    }
}

private actor LoggedMacScreens: MacScreensHolding {
    private let log: DisplayCallLog
    private var isRefusing = false
    private var holdsNextStart = false
    private var starting: CheckedContinuation<Void, Never>?
    private var heldStart: CheckedContinuation<Void, Never>?
    private var onEnd: (@Sendable () async -> Void)?

    init(log: DisplayCallLog) {
        self.log = log
    }

    func refuseNextHold() { isRefusing = true }
    func endByItself() async { await onEnd?() }

    func hold(on _: UInt32, onEnd: @escaping @Sendable () async -> Void) async -> Bool {
        log.add("hold")
        self.onEnd = onEnd
        if holdsNextStart {
            holdsNextStart = false
            await withCheckedContinuation { continuation in
                heldStart = continuation
                starting?.resume()
                starting = nil
            }
        }
        defer { isRefusing = false }
        return !isRefusing
    }

    func holdNextStart() { holdsNextStart = true }

    func waitUntilStarting() async {
        if heldStart == nil {
            await withCheckedContinuation { starting = $0 }
        }
    }

    func finishHeldStart() {
        heldStart?.resume()
        heldStart = nil
    }

    func letGo(of _: UInt32) async {
        log.add("let go")
    }
}

private actor LoggedDisplayDriver: VirtualDisplayDriver {
    private let log: DisplayCallLog
    private var captureSource: CountingDisplayCaptureSource?
    private var leaseID: UUID?

    init(log: DisplayCallLog) {
        self.log = log
    }

    func show(on captureSource: CountingDisplayCaptureSource) {
        self.captureSource = captureSource
    }

    func isAvailable() async -> Bool { true }

    func createDisplay(name _: String, mode: RetinaDisplayMode, serial _: UInt32) async -> VirtualDisplayHandleInfo? {
        let info = VirtualDisplayHandleInfo(leaseID: UUID(), displayID: 900)
        leaseID = info.leaseID
        log.add("create")
        let display = DisplayDescriptor(
            id: info.displayID,
            name: "Vetro Display",
            width: UInt16(clamping: mode.pointWidth),
            height: UInt16(clamping: mode.pointHeight),
            scaleFactor: 2
        )
        if let captureSource {
            await captureSource.setDisplays(captureSource.displays + [display])
        }
        return info
    }

    func applyMode(leaseID: UUID, mode _: RetinaDisplayMode) async -> Bool {
        self.leaseID == leaseID
    }

    func releaseDisplay(leaseID: UUID) async {
        guard self.leaseID == leaseID else {
            return
        }
        self.leaseID = nil
        log.add("release")
        if let captureSource {
            await captureSource.setDisplays(captureSource.displays.filter { $0.id != 900 })
        }
    }

    func isDisplayOnline(_: UInt32) async -> Bool {
        leaseID != nil
    }
}
