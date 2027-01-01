import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("The row for alerts on the Mac")
@MainActor
struct HostAlertRowTests {
    @Test(
        "A build with no alerts has no row and no search result for them [control:host-alert-no-row]",
        arguments: [(AlertRoute.notInThisBuild, false), (.ready, true), (.noAccount, true)]
    )
    func buildWithNoAlertsHasNoRow(route: AlertRoute, isShown: Bool) {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.alerts = HostAlertState(services: HostAlertServices(
            settings: HostAlertSettings(),
            sender: AlertRecorder(route: route)
        ))
        let missing = host.missingFunctions
        for query in ["Alert My Phone", "Notifications", "iCloud"] {
            #expect(HostFunction.matching(query, leavingOut: missing).contains(.phoneAlerts) == isShown, "\(query)")
        }
        #expect(missing.contains(.phoneAlerts) != isShown)
    }
}
