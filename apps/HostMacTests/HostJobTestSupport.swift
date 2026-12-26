import CoreProtocol
import Foundation
import NetworkAdapters
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
struct JobMac {
    let harness: BiometricUnlockTestHarness
    let windows: FakeJobWindows
    let revision: UInt64
    let jobID = UUID()

    static let question: [FakePart] = [.text("Replace the file?"), .button("Replace"), .button("Keep Both")]

    static func start(
        showing parts: [FakePart] = [.bar(20)],
        interval: Duration = .milliseconds(20)
    ) async throws -> Self {
        let windows = FakeJobWindows([.window("Film.mov", parts)])
        let observer = FakeFrontmostAppObserver()
        observer.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.film"), name: "Film"),
            opensWebPages: false
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer, accessibilityPort: windows)
        )
        harness.controller.productivity.jobLookInterval = interval
        harness.controller.productivity.jobSignInterval = .milliseconds(20)
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        return Self(harness: harness, windows: windows, revision: revision)
    }

    func follow() async throws {
        try await send(.jobRequest(.follow(id: jobID)))
    }

    func nextState() async throws -> JobState {
        try await next { message in
            if case let .jobState(state) = message { state } else { nil }
        }
    }

    func nextPhase() async throws -> JobPhase {
        try await nextState().phase
    }

    func nextDialog() async throws -> JobDialog {
        try await next { message in
            guard case let .jobState(state) = message, case let .asks(dialog) = state.phase else {
                return nil
            }
            return dialog
        }
    }

    func nextSign(for dialogID: UUID, after earlier: UInt64 = 0) async throws -> UInt64 {
        try await next { message in
            if case .jobSign(dialogID, let number) = message, number > earlier { number } else { nil }
        }
    }

    func answer(_ action: JobAction, to dialogID: UUID, sign: UInt64? = nil) async throws -> JobAnswerResult {
        let number = if let sign { sign } else { try await nextSign(for: dialogID) }
        try await sendAnswer(action, to: dialogID, sign: number)
        return try await nextResult(for: dialogID)
    }

    func sendAnswer(_ action: JobAction, to dialogID: UUID, sign: UInt64) async throws {
        try await send(.jobRequest(.answer(
            JobAnswer(jobID: jobID, dialogID: dialogID, surfaceRevision: revision, sign: sign, action: action)
        )))
    }

    func nextPong(_ timestampMs: UInt64) async throws {
        _ = try await next { $0 == .pong(timestampMs: timestampMs) ? true : nil }
    }

    func nextResult(for dialogID: UUID) async throws -> JobAnswerResult {
        try await next { message in
            if case .jobAnswerResult(dialogID, let result) = message { result } else { nil }
        }
    }

    func holdLog(
        at step: ReferenceWritableKeyPath<ApprovalLogDouble, @Sendable () -> Void>
    ) -> (log: ApprovalLogDouble, hold: DispatchSemaphore) {
        let (log, hold) = (ApprovalLogDouble(), DispatchSemaphore(value: 0))
        log[keyPath: step] = { hold.wait() }
        harness.controller.care.approvalAuditWriter = CareAuditWriter(auditLog: log)
        return (log, hold)
    }

    private func next<Value>(_ match: (ControlMessage) -> Value?) async throws -> Value {
        while true {
            if let value = try await match(harness.nextControlMessage()) {
                return value
            }
        }
    }

    func send(_ message: ControlMessage) async throws {
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }
}
