import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import VetroClient

enum AppLock: CaseIterable {
    case off
    case on

    @MainActor var controller: FaceIDLockController {
        let controller = FaceIDLockController(
            authPort: CountingPrivacyAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        if self == .on {
            #expect(controller.enableLock())
        }
        return controller
    }
}

@MainActor
extension BiometricContinuationGate {
    func finish(
        _ outcome: BiometricUnlockClientOutcome,
        on store: WorkspaceStore,
        until isOver: @MainActor () -> Bool
    ) async throws {
        await store.handleScenePhaseChange(.inactive)
        await resume(with: outcome)
        try await waitForClientCondition { isOver() }
        await store.handleScenePhaseChange(.active)
        if outcome != .authenticated, store.faceIDLockController.isLocked {
            await store.unlockWithFaceID()
        }
        #expect(!store.faceIDLockController.isLocked)
    }
}

extension ClientBiometricUnlockTests {
    func approvalPhone(
        _ lock: AppLock = .off,
        paired: Data? = pairedBiometrics,
        current: Data? = pairedBiometrics,
        isPhone: Bool = true
    ) async throws -> ApprovalPhone {
        let gate = BiometricContinuationGate()
        let checks = CheckCounter()
        let (store, transport) = try await makeConnectedStore(
            lockController: lock.controller,
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { isPhone },
                evaluateBiometrics: { _ in
                    checks.start()
                    return await withTaskCancellationHandler {
                        await gate.wait()
                    } onCancel: {
                        checks.stop()
                    }
                },
                readBiometricState: { current }
            ),
            biometricState: paired
        )
        return ApprovalPhone(store: store, transport: transport, gate: gate, checks: checks)
    }
}

final class CheckCounter: Sendable {
    private let state = Mutex((started: 0, stopped: 0))

    var started: Int {
        state.withLock { $0.started }
    }

    var stopped: Int {
        state.withLock { $0.stopped }
    }

    func start() {
        state.withLock { $0.started += 1 }
    }

    func stop() {
        state.withLock { $0.stopped += 1 }
    }
}

@MainActor
struct ApprovalPhone {
    let store: WorkspaceStore
    let transport: ScriptedHostUpdateTransport
    let gate: BiometricContinuationGate
    let checks: CheckCounter

    func receiveRequest() async throws -> ApprovalRequest {
        let request = try ApprovalRequest.sample()
        try await transport.enqueueControl(.approvalRequest(request))
        for _ in 0 ..< 100 where store.approvals.inbox.shown?.id != request.id {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.approvalCard?.id == request.id)
        store.openApproval(request.id)
        store.approvalPanelAppeared(at: .now - .seconds(1))
        return request
    }

    func finishCheck(_ outcome: BiometricUnlockClientOutcome) async throws {
        try await gate.finish(outcome, on: store) { !store.isApprovalPromptOpen }
    }

    func answers() async -> [ApprovalAnswer] {
        await transport.sentControlMessages.compactMap {
            if case let .approvalAnswer(answer) = $0 { answer } else { nil }
        }
    }
}
