import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("Host Care Send Audit Hardening Tests", .serialized)
struct HostCareSendAuditHardeningTests {
    @Test("Genuine socket failure with concurrent teardown logs failed instead of refused_not_ready")
    @MainActor
    func genuineSocketFailureWithConcurrentTeardownLogsFailedNotRefusedNotReady() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let auditLog = HostAuditLog(directoryURL: fixture.auditDir)
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)
        let arbiter = try #require(controller.sessionArbiter)
        let sessionID = try #require(controller.activeSessionID)
        let peerKey = try #require(controller.activePeerPublicKey)

        let armed = Mutex(true)
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            let shouldFail = armed.withLock { current -> Bool in
                guard current else { return false }
                current = false
                return true
            }
            if shouldFail {
                await controller.handleSessionEvent(
                    .disconnected(sessionID: sessionID, peerPublicKey: peerKey, wasPreempted: false)
                )
                throw .connectionClosed
            }
            try await proceed()
        }

        let listReq = UUID()
        try await HostCleanupTestSupport.sendControl(.listCareApps(requestID: listReq), on: client)
        let settled = await waitUntil {
            auditLog.readEntries().filter { $0.requestID == listReq.uuidString }.count == 2
        }
        #expect(settled)
        let entries = auditLog.readEntries().filter { $0.requestID == listReq.uuidString }
        #expect(entries.map(\.result) == ["started", "failed"])

        await client.close()
        await controller.stopHosting()
    }

    @Test("Late view-only revocation before transport submit preserves refused_view_only across teardown")
    @MainActor
    func lateTransportRevocationWithConcurrentTeardownPreservesRefusedViewOnly() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let auditLog = HostAuditLog(directoryURL: fixture.auditDir)
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)
        let arbiter = try #require(controller.sessionArbiter)
        let sessionID = try #require(controller.activeSessionID)
        let peerKey = try #require(controller.activePeerPublicKey)

        let armed = Mutex(true)
        let viewOnlyTask = Mutex<Task<Void, Never>?>(nil)
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            let shouldRevoke = armed.withLock { current -> Bool in
                guard current else { return false }
                current = false
                return true
            }
            if shouldRevoke {
                let task = Task { @MainActor in
                    await controller.setViewOnly(true)
                }
                viewOnlyTask.withLock { $0 = task }
                let deadline = ContinuousClock.now + .seconds(2)
                while await !controller.isViewOnly, ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(2))
                }
                await controller.handleSessionEvent(
                    .disconnected(sessionID: sessionID, peerPublicKey: peerKey, wasPreempted: false)
                )
            }
            try await proceed()
        }

        let listReq = UUID()
        try await HostCleanupTestSupport.sendControl(.listCareApps(requestID: listReq), on: client)
        let settled = await waitUntil {
            auditLog.readEntries().filter { $0.requestID == listReq.uuidString }.count == 2
        }
        #expect(settled)
        let entries = auditLog.readEntries().filter { $0.requestID == listReq.uuidString }
        #expect(entries.map(\.result) == ["started", "refused_view_only"])

        var receivedAppList = false
        if let frame = try? await client.receiveFrame(),
           let message = try? ControlMessage.decode(frame.payload),
           case .careAppList = message {
            receivedAppList = true
        }
        #expect(!receivedAppList)

        await viewOnlyTask.withLock { $0 }?.value
        await client.close()
        await controller.stopHosting()
    }

    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(3),
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}
