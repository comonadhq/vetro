import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

extension HostUninstallTests {
    @Test(
        "The Mac refuses a preview after 10 minutes and removes nothing [control:care-preview-age]",
        arguments: [
            (Duration.seconds(599), CareActionStatus.done),
            (Duration.seconds(600), CareActionStatus.refusedStalePreview)
        ]
    )
    func confirmOfAnOldPreviewIsStale(age: Duration, expected: CareActionStatus) async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let start = ContinuousClock.now
        let elapsed = Mutex(Duration.zero)
        let auditLog = InMemoryCareAuditLog()
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: auditLog,
            runningApps: StubRunningApplicationsPort(),
            clock: { start + elapsed.withLock { $0 } }
        )
        let client = try await startPairedSession(on: controller)
        let preview = try await requestUninstallPreview(path: fixture.sketchApp.path, on: client)

        elapsed.withLock { $0 = age }
        try await sendControl(
            .confirmCarePreview(requestID: UUID(), previewID: preview.previewID, kind: .uninstall),
            on: client
        )
        let result = try await receiveCareActionResult(on: client)

        #expect(result.status == expected)
        #expect(FileManager.default.fileExists(atPath: fixture.sketchApp.path) == (expected != .done))
        #expect(auditLog.snapshot().last?.result == CareAuditFormatter.statusLabel(expected))
        await client.close()
        await controller.stopHosting()
    }
}
