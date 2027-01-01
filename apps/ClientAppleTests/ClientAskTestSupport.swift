import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    func askPhone(_ lock: AppLock = .off, macTellsIfAskIsOn: Bool = true) async throws -> AskPhone {
        let gate = BiometricContinuationGate()
        let counter = CheckCount()
        let (store, transport) = try await makeConnectedStore(
            lockController: lock.controller,
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in
                    counter.value.withLock { $0 += 1 }
                    return await gate.wait()
                },
                readBiometricState: { pairedBiometrics }
            ),
            biometricState: pairedBiometrics
        )
        let phone = AskPhone(store: store, transport: transport, gate: gate, counter: counter)
        if macTellsIfAskIsOn {
            try await phone.receiveReadiness(true)
        }
        return phone
    }
}

final class CheckCount: Sendable {
    let value = Mutex(0)
}

struct SentAsk {
    let id: UUID
    let request: AskRequest
}

extension ScriptedHostUpdateTransport {
    var sentAsks: [SentAsk] {
        sentControlMessages.compactMap {
            if case let .askRequest(id, request) = $0 { SentAsk(id: id, request: request) } else { nil }
        }
    }
}

struct AskPhone {
    let store: WorkspaceStore
    let transport: ScriptedHostUpdateTransport
    let gate: BiometricContinuationGate
    let counter: CheckCount

    var checkCount: Int {
        counter.value.withLock { $0 }
    }

    func requests() async -> [SentAsk] {
        await transport.sentAsks
    }

    func answers() async -> [ApprovalAnswer] {
        await transport.sentControlMessages.compactMap {
            if case let .approvalAnswer(answer) = $0 { answer } else { nil }
        }
    }

    @MainActor
    func receiveReadiness(_ isOn: Bool) async throws {
        try await transport.enqueueControl(.askReadiness(isOn: isOn))
        try await waitForClientCondition { store.screenState.isAskOnMac == isOn }
    }

    @MainActor
    func finishCheck(_ outcome: BiometricUnlockClientOutcome) async throws {
        try await gate.finish(outcome, on: store) { store.ask.checkTask == nil }
    }

    @MainActor
    func finishStepCheck(_ outcome: BiometricUnlockClientOutcome) async throws {
        try await gate.finish(outcome, on: store) { !store.isApprovalPromptOpen }
    }

    @MainActor
    func start(_ words: String) async throws -> UUID {
        let needsCheck = store.needsBiometricCheckForMacAction
        store.startAsk(words)
        if needsCheck {
            try await finishCheck(.authenticated)
        } else {
            try await waitForClientCondition { store.ask.id != nil && store.ask.checkTask == nil }
        }
        return try #require(store.ask.id)
    }

    @MainActor
    func receive(_ id: UUID, _ state: AskState) async throws {
        try await transport.enqueueControl(.askState(id: id, state))
        try await waitForClientCondition { store.ask.state == state }
    }

    @MainActor
    func receiveStep(_ id: UUID) async throws -> ApprovalRequest {
        try await receive(id, .proposed)
        let step = try AskStep(app: "Letter", target: .sample("Save"), action: .press, isFoundByAI: false)
        let request = try ApprovalRequest.sample(subject: .askStep(step))
        try await transport.enqueueControl(.approvalRequest(request))
        return request
    }
}

extension AskTarget {
    static func sample(
        _ name: String,
        x: UInt16 = 6000,
        y: UInt16 = 6000,
        kind: AskTargetKind = .button
    ) throws -> Self {
        try Self(
            name: name,
            kind: kind,
            frame: PictureFrame(x: x, y: y, width: 3000, height: 1500),
            isInWebPage: false
        )
    }
}
