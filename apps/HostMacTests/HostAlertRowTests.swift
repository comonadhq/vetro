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
        let functions = HostFunction.offered(alerts: route)
        for query in ["Alert My Phone", "Notifications", "iCloud"] {
            #expect(HostFunction.matching(query, among: functions).contains(.phoneAlerts) == isShown, "\(query)")
        }
        #expect(functions.count == HostFunction.all.count - (isShown ? 0 : 1))

        let text = try visibleText(
            of: ApprovalsPane(controller: harness.controller),
            size: CGSize(width: 700, height: 1400),
            expecting: ["Test Request", "No answer in 2 minutes means no"]
        )
        #expect(text.contains("only while Vetro is open there and connected"), "\(text)")
        #expect(text.localizedCaseInsensitiveContains("alert") == isShown, "\(route) \(text)")
        #expect(text.contains("not signed in to iCloud") == (route == .noAccount), "\(text)")
    }
}
