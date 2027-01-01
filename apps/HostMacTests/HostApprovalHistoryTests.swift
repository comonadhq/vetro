import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Approvals in the history of the Mac", .timeLimit(.minutes(1)))
@MainActor
struct HostApprovalHistoryTests {
    @Test("The end of a request stays with its phone, also when the next one is here [control:host-approval-history]")
    func requestStaysWithItsPhone() async throws {
        let nextKey = NoisePrivateKey()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            extraPeers: [PairedPeer(
                id: "peer-next",
                name: "Guest iPhone",
                publicKey: nextKey.publicKey,
                pairedAtUnixSeconds: 2000
            )]
        )
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }
        let (controller, log, hold) = (harness.controller, ApprovalLogDouble(), DispatchSemaphore(value: 0))
        defer { hold.signal() }
        log.onRecord = { hold.wait() }
        controller.care.approvalAuditWriter = CareAuditWriter(auditLog: log)
        let test = Task { await controller.sendTestApproval() }
        _ = try await harness.nextApprovalRequest()

        await harness.client.close()
        try await waitUntilMain { controller.activeSessionID == nil }
        let next = ClientQuicTransport(clientStaticKey: nextKey)
        let port = try #require(controller.listeningPort)
        _ = try await next.connect(host: "127.0.0.1", port: port, hostPublicKey: harness.hostPublicKey)
        try await waitUntilMain { controller.activePeerPublicKey == nextKey.publicKey }
        hold.signal()
        await test.value

        let request = controller.history.entries.filter { $0.reference != nil }
        #expect(request.map(\.event) == [.withdrawn, .requested])
        #expect(Set(request.map(\.peer)) == [harness.clientKey.publicKey.hexString])
        await next.close()
    }
}
