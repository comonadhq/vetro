import CoreGraphics
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("The row for alerts on the Mac")
@MainActor
struct HostAlertRowTests {
    @Test(
        "A build with no alerts has no row, no search result and no text for them [control:host-alert-no-row]",
        arguments: [(AlertRoute.notInThisBuild, false), (.ready, true), (.noAccount, true)]
    )
    func buildWithNoAlertsSaysNothing(route: AlertRoute, isShown: Bool) async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        harness.useAlerts(AlertRecorder(route: route))
        let missing = harness.controller.missingFunctions
        for query in ["Alert My Phone", "Notifications", "iCloud"] {
            #expect(HostFunction.matching(query, leavingOut: missing).contains(.phoneAlerts) == isShown, "\(query)")
        }
        #expect(missing.contains(.phoneAlerts) != isShown)

        let always = ["Test Request", "only while Vetro is open there and connected"]
        let rowName = "Alert My Phone When Vetro Is Closed There"
        let noAccount = "not signed in to iCloud"
        let wanted = always + (isShown ? [rowName] : []) + (route == .noAccount ? [noAccount] : [])
        let text = try visibleText(
            of: ApprovalsPane(controller: harness.controller),
            size: CGSize(width: 700, height: 1400),
            expecting: wanted
        )
        for line in wanted {
            #expect(text.contains(line), "\(route) \(text)")
        }
        #expect(isShown || !text.localizedCaseInsensitiveContains("alert"), "\(route) \(text)")
        #expect(route == .noAccount || !text.contains(noAccount), "\(route) \(text)")
    }
}
