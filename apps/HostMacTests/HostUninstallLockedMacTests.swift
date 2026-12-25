import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

extension HostUninstallTests {
    @Test("A locked Mac starts no removal of an app until the unlock [control:uninstall-locked-start]")
    func lockedMacStartsNoRemoval() async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let power = UnlockTestPowerPort(initialLocked: false)
        let log = InMemoryCareAuditLog()
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: log,
            runningApps: StubRunningApplicationsPort(),
            power: power
        )
        let client = try await startPairedSession(on: controller)
        let preview = try await requestUninstallPreview(path: fixture.sketchApp.path, on: client)

        power.setScreenLocked(true)
        let starts: [ControlMessage] = [
            .listCareApps(requestID: UUID()),
            .requestCarePreview(requestID: UUID(), target: .uninstall(bundlePath: fixture.sketchApp.path)),
            .confirmCarePreview(requestID: UUID(), previewID: preview.previewID)
        ]
        for start in starts {
            try await sendControl(start, on: client)
            #expect(try await receiveCareActionResult(on: client).status == .refusedNotReady)
        }
        #expect(FileManager.default.fileExists(atPath: fixture.sketchApp.path))
        #expect(log.snapshot().suffix(3).map(\.result) == Array(repeating: "refused_not_ready", count: 3))

        power.setScreenLocked(false)
        try await sendControl(starts[2], on: client)
        #expect(try await receiveCareActionResult(on: client).status == .done)
        #expect(!FileManager.default.fileExists(atPath: fixture.sketchApp.path))
        await client.close()
        await controller.stopHosting()
    }

    @Test("A removal that runs goes on when the Mac locks itself [control:uninstall-locked-running]")
    func runningRemovalGoesOn() async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let power = UnlockTestPowerPort(initialLocked: false)
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: InMemoryCareAuditLog(),
            runningApps: StubRunningApplicationsPort(),
            power: power,
            filePort: CareFiles(
                trashDirectoryOverride: fixture.trashDir,
                onBeforeTrashRename: { power.setScreenLocked(true) }
            )
        )
        let client = try await startPairedSession(on: controller)
        let preview = try await requestUninstallPreview(path: fixture.sketchApp.path, on: client)
        try await sendControl(.confirmCarePreview(requestID: UUID(), previewID: preview.previewID), on: client)

        #expect(try await receiveCareActionResult(on: client).status == .done)
        #expect(power.isScreenLocked())
        #expect(!FileManager.default.fileExists(atPath: fixture.sketchApp.path))
        await client.close()
        await controller.stopHosting()
    }
}
