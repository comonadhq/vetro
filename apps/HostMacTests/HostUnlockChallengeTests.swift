import AppKit
import CoreProtocol
import Foundation
import NetworkAdapters
import Security
import SwiftUI
import Synchronization
import Testing
@testable import VetroHost

@Suite("An unlock request ends with its lock, its time and its first answer")
@MainActor
struct HostUnlockChallengeTests {
    private static let secret = "Unlock-Challenge-Secret!"

    @Test("A Mac clock that goes back does not extend an unlock request [control:host-unlock-monotonic-expiry]")
    func clockThatGoesBackDoesNotExtendARequest() async throws {
        let harness = try await Self.startReadyMac()
        defer { Task { await harness.stop() } }
        let challenge = try await harness.requestChallenge(requestID: UUID())

        harness.clockBox.advance(by: 31)
        harness.clockBox.stepWallClock(by: -3600)

        #expect(try await harness.approve(challenge) == .refusedExpiredOrReplay)
        #expect(harness.injector.count() == 0)
    }

    @Test("A Mac clock that jumps forward gives no fourth attempt [control:host-unlock-monotonic-window]")
    func clockThatJumpsForwardGivesNoFourthAttempt() async throws {
        let harness = try await Self.startReadyMac()
        defer { Task { await harness.stop() } }
        for _ in 0 ..< 3 {
            let challenge = try await harness.requestChallenge(requestID: UUID())
            #expect(try await harness.approve(challenge, outcome: .failed) == .refusedBiometryFailed)
        }

        harness.clockBox.advance(by: 1)
        harness.clockBox.stepWallClock(by: 60)

        #expect(try await harness.refusalOfARequest() == .refusedRateLimited)
    }

    @Test("A wrong answer ends the unlock request and counts as an attempt [control:host-unlock-wrong-answer]")
    func wrongAnswerEndsTheRequestAndCounts() async throws {
        let harness = try await Self.startReadyMac()
        defer { Task { await harness.stop() } }
        let challenge = try await harness.requestChallenge(requestID: UUID())

        #expect(try await harness.approve(challenge, nonce: Data(repeating: 7, count: 32)) == .refusedExpiredOrReplay)
        #expect(try await harness.approve(challenge) == .refusedExpiredOrReplay)
        #expect(harness.injector.count() == 0)

        #expect(try await harness.approve(challenge) == .refusedExpiredOrReplay)
        #expect(try await harness.refusalOfARequest() == .refusedRateLimited)
    }

    @Test("A Mac that cannot write its log types nothing [control:host-unlock-log-first]")
    func macThatCannotWriteItsLogTypesNothing() async throws {
        let harness = try await Self.startReadyMac()
        defer { Task { await harness.stop() } }
        let challenge = try await harness.requestChallenge(requestID: UUID())

        try FileManager.default.removeItem(at: harness.auditDir)
        try Data().write(to: harness.auditDir)

        #expect(try await harness.approve(challenge) == .failedUnlockDidNotClear)
        #expect(harness.injector.count() == 0)
        #expect(harness.powerPort.wakeCallCount() == 0)
        #expect(
            harness.controller.lastErrorMessage
                == "Vetro did not unlock this Mac, because it could not write its log. Free some disk space."
        )

        try FileManager.default.removeItem(at: harness.auditDir)
        harness.controller.lastError = nil
        let next = try await harness.requestChallenge(requestID: UUID())
        #expect(try await harness.approve(next, outcome: .cancelled) == .refusedBiometryFailed)
        #expect(harness.controller.lastErrorMessage == nil)
    }

    @Test("Lines about the clean-up of the Mac cannot push the unlock lines out [control:host-unlock-own-log]")
    func unlockLinesHaveTheirOwnLog() async {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let care = HostCareState(services: HostCareServices(homeDirectoryPath: home.path), enableBonjour: true)

        #expect(await care.unlockAuditWriter.record(Self.line(.biometricUnlockAttempt)))
        #expect(await care.auditWriter.record(Self.line(.hostUpdateCheck)))
        #expect(await care.approvalAuditWriter.record(Self.line(.approval(.test))))
        #expect(await care.auditWriter(for: .cleanupPreview).record(Self.line(.care(.cleanupPreview))))

        let folder = HostAuditLog.defaultApplicationSupportDirectory(homeDirectoryURL: home)
        let unlockLog = HostAuditLog(directoryURL: folder.appendingPathComponent("unlock"))
        #expect(unlockLog.readEntries().map(\.action) == ["biometric_unlock_attempt"])
        let approvalLog = HostAuditLog(directoryURL: folder.appendingPathComponent("approvals"))
        #expect(approvalLog.readEntries().map(\.action) == ["approval_test"])
        let requestLog = HostAuditLog(directoryURL: folder.appendingPathComponent("requests"))
        #expect(requestLog.readEntries().map(\.action) == ["cleanup_preview"])
        #expect(HostAuditLog(directoryURL: folder).readEntries().map(\.action) == ["host_update_check"])
    }

    @Test("The log has the start of an unlock before its result")
    func logHasTheStartBeforeTheResult() async throws {
        let harness = try await Self.startReadyMac()
        defer { Task { await harness.stop() } }
        let challenge = try await harness.requestChallenge(requestID: UUID())

        #expect(try await harness.approve(challenge) == .unlocked)

        #expect(harness.auditLog.readEntries().map(\.result) == ["enabled", "challenge_issued", "started", "unlocked"])
    }

    @Test("A flood of refused requests writes 10 lines each minute [control:host-unlock-log-budget]")
    func floodOfRefusedRequestsWritesTenLinesEachMinute() async throws {
        let harness = try await Self.startReadyMac()
        defer { Task { await harness.stop() } }
        harness.powerPort.setScreenLocked(false)

        for _ in 0 ..< 25 {
            #expect(try await harness.refusalOfARequest() == .refusedNotLocked)
        }

        let refusals = harness.auditLog.readEntries().filter { $0.result == "refused_not_locked" }
        #expect(refusals.count == 10)
        #expect(refusals.last?.denials.map(\.reason) == ["refused_not_locked", "next_refusals_not_recorded"])

        harness.clockBox.advance(by: 60)
        _ = try await harness.refusalOfARequest()
        #expect(harness.auditLog.readEntries().filter { $0.result == "refused_not_locked" }.count == 11)
    }

    @Test("An unlock request ends when the Mac unlocks and locks again [control:host-unlock-new-lock]")
    func requestEndsWhenTheMacUnlocksAndLocksAgain() async throws {
        let harness = try await Self.startReadyMac()
        defer { Task { await harness.stop() } }
        let challenge = try await harness.requestChallenge(requestID: UUID())

        for isLocked in [false, true] {
            harness.powerPort.setScreenLocked(isLocked)
            await harness.controller.handleObservedScreenLockChange(isLocked)
        }

        #expect(try await harness.approve(challenge) == .refusedExpiredOrReplay)
        #expect(harness.injector.count() == 0)
    }

    @Test("A read of the password leaves no bytes of it in memory [control:host-unlock-password-bytes]")
    func readOfThePasswordLeavesNoBytes() throws {
        let backend = ExposedKeychainBackend(password: Self.secret)

        #expect(try HostUnlockPasswordStore(backend: backend).loadPassword() == Self.secret)

        #expect(backend.bytesInMemory() == [UInt8](repeating: 0, count: Self.secret.utf8.count))
    }

    @Test("The setup sheet forgets both password fields when it closes [control:host-unlock-sheet-clear]")
    func setupSheetForgetsBothFieldsWhenItCloses() async throws {
        let draft = RemoteUnlockDraft()
        draft.password = Self.secret
        draft.confirmation = Self.secret
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: RemoteUnlockSetupSheet(controller: makeRemoteSetupHost(hostTailnet: nil), draft: draft)
        )
        window.orderFront(nil)
        try await waitUntilMain { window.contentView?.fittingSize.height ?? 0 > 100 }
        #expect(draft.isComplete)

        window.contentView = nil
        window.orderOut(nil)

        try await waitUntilMain { draft.password.isEmpty && draft.confirmation.isEmpty }
    }

    @Test(
        "The copy that the Keychain gives has no bytes of the password after a read [control:host-unlock-keychain-copy]"
    )
    func copyOfTheKeychainIsClearAfterARead() throws {
        for secret in ["Short-Pass!", Self.secret] {
            let copy = KeychainCopy(secret)
            let backend = SystemKeychainRecordBackend(
                environment: [:],
                processEnvironment: [:],
                operations: copy.operations
            )

            #expect(try HostUnlockPasswordStore(backend: backend).loadPassword() == secret)

            #expect(copy.bytes == [UInt8](repeating: 0, count: secret.utf8.count))
        }
    }

    private static func line(_ action: HostAuditAction) -> CareAuditAttempt {
        CareAuditAttempt(
            deviceName: "Owner iPhone",
            peerKeyFingerprint: "sha256:1",
            sessionID: nil,
            requestID: UUID(),
            previewID: nil,
            auditAction: action,
            outcome: .started
        )
    }

    private static func startReadyMac() async throws -> BiometricUnlockTestHarness {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret
        )
        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()
        return harness
    }
}

private extension BiometricUnlockTestHarness {
    func approve(
        _ challenge: UnlockChallengePayload,
        nonce: Data? = nil,
        outcome: BiometricUnlockClientOutcome = .authenticated
    ) async throws -> UnlockActionStatus {
        let approval = try UnlockApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: nonce ?? challenge.nonce,
            biometricOutcome: outcome
        )
        return try await sendAndAwaitUnlockResult(.submitUnlockApproval(approval)).status
    }

    func refusalOfARequest() async throws -> UnlockActionStatus {
        try await sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: UUID())).status
    }
}

private final class ExposedKeychainBackend: KeychainRecordBackend, @unchecked Sendable {
    private let bytes: UnsafeMutableRawBufferPointer

    init(password: String) {
        bytes = .allocate(byteCount: password.utf8.count, alignment: 1)
        bytes.copyBytes(from: password.utf8)
    }

    deinit {
        bytes.deallocate()
    }

    func bytesInMemory() -> [UInt8] {
        [UInt8](bytes)
    }

    func readData(service _: String, account _: String) throws(NetworkAdapterError) -> Data? {
        bytes.baseAddress.map { Data(bytesNoCopy: $0, count: bytes.count, deallocator: .none) }
    }

    func writeData(
        _: Data,
        service _: String,
        account _: String,
        accessibleAfterFirstUnlock _: Bool
    ) throws(NetworkAdapterError) {}

    func deleteData(service _: String, account _: String) throws(NetworkAdapterError) {}
}

private final class KeychainCopy: @unchecked Sendable {
    private let data: NSMutableData

    init(_ secret: String) {
        data = NSMutableData(data: Data(secret.utf8))
    }

    var bytes: [UInt8] {
        [UInt8](Data(referencing: data))
    }

    var operations: SecurityKeychainOperations {
        SecurityKeychainOperations(
            copyMatching: { [self] _, result in
                result?.pointee = [kSecValueData as String: data] as NSDictionary
                return SecurityKeychainOperations.statusSuccess
            },
            update: { _, _ in SecurityKeychainOperations.statusSuccess },
            add: { _, _ in SecurityKeychainOperations.statusSuccess },
            delete: { _ in SecurityKeychainOperations.statusSuccess }
        )
    }
}
