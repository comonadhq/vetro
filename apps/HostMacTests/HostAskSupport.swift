import AskEngine
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import AccessibilityReader
@testable import VetroHost

enum AskStop: CaseIterable {
    case person
    case lock
    case passwordField
    case viewOnly
    case silence
    case finger
    case turnedOff
    case newPicture
    case mode
    case provider

    var end: AskEnd {
        switch self {
        case .person: .stopped
        case .lock: .blocked(.screenLocked)
        case .passwordField: .blocked(.passwordField)
        case .viewOnly: .blocked(.viewOnly)
        case .silence: .lost
        case .finger: .fingerTookOver
        case .turnedOff: .turnedOff
        case .newPicture: .changed
        case .mode, .provider: .stopped
        }
    }
}

enum ClosedMac: CaseIterable {
    case locked
    case passwordField

    var reason: InputBlockReason {
        self == .locked ? .screenLocked : .passwordField
    }

    func close(_ port: UnlockTestPowerPort) {
        switch self {
        case .locked: port.setScreenLocked(true)
        case .passwordField: port.setSecureEventInputEnabled(true)
        }
    }
}

struct FixedAnswer: AskModel {
    let state = AskModelState.ready
    let answer: String

    init(_ answer: String) {
        self.answer = answer
    }

    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? {
        answer
    }
}

@MainActor
final class AskMac {
    let harness: BiometricUnlockTestHarness
    let windows: FakeJobWindows
    let revision: UInt64
    private var id = UUID()

    init(harness: BiometricUnlockTestHarness, windows: FakeJobWindows, revision: UInt64) {
        self.harness = harness
        self.windows = windows
        self.revision = revision
    }

    static func start(
        isOn: Bool = true,
        model: (any AskModel)? = nil,
        waits: HostWaits = HostWaits()
    ) async throws -> AskMac {
        let windows = FakeJobWindows([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100),
            .button("Archive").placed(x: 200, y: 100),
            .button("Next Page").placed(x: 300, y: 100),
            .button("Next Page").placed(x: 300, y: 200),
            .button("Far").placed(x: 90000, y: 100),
            FakePart(role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 200, width: 90, height: 20))
        ])])
        let observer = FakeFrontmostAppObserver()
        observer.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            opensWebPages: false
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer, accessibilityPort: windows),
            waits: waits
        )
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        harness.controller.ask = HostAskState(services: HostAskServices(settings: HostAskSettings(), model: model))
        harness.controller.turnAsk(isOn)
        return AskMac(harness: harness, windows: windows, revision: revision)
    }

    func ask(_ words: String) async throws {
        id = UUID()
        try await send(.start(AskText(words)))
    }

    func send(_ request: AskRequest) async throws {
        try await harness.send(.askRequest(id: id, request))
    }

    func nextState() async throws -> AskState {
        try await harness.awaitMessage { [id] message in
            if case .askState(id, let state) = message { state } else { nil }
        }
    }

    func stateAfterLooking() async throws -> AskState {
        #expect(try await nextState() == .looking)
        return try await nextState()
    }

    func nextEnd() async throws -> AskEnd {
        try await harness.awaitMessage { [id] message in
            if case .askState(id, .ended(let end)) = message { end } else { nil }
        }
    }

    func nextStep() async throws -> (approval: ApprovalRequest, step: AskStep) {
        try await harness.awaitMessage { message in
            guard case let .approvalRequest(request) = message, case let .askStep(step) = request.subject else {
                return nil
            }
            return (request, step)
        }
    }

    func answer(_ request: ApprovalRequest, _ decision: ApprovalDecision) async throws {
        try await harness.answer(request, decision)
    }

    func changePicture() async throws {
        let sessionID = try #require(harness.controller.activeSessionID)
        await harness.controller.inputEngine.invalidateSurface(sessionID: sessionID, reason: .geometryChanged)
    }

    func click() async throws {
        try await sendInput(.pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5))
    }

    func sendInput(_ event: InputEvent) async throws {
        let input = try SurfaceInput(surfaceRevision: revision, event: event)
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: input.encode()))
    }
}

enum EventDuringPress: CaseIterable, Sendable {
    case newPicture
    case finger
    case turnedOff
}
