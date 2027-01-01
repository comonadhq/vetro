import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@Suite("Route Diagnostic and Revoke Copy")
struct RouteDiagnosticCopyTests {
    @Test("Only a Cloudflare reason offers the Cloudflare sign-in [control:check-cloudflare-step]", arguments: [
        (RouteDiagnosticStatus.authFailed(.cloudflareAccessSignInRequired), true),
        (.authFailed(.cloudflareAccessDenied), true),
        (.authFailed(.hostIdentityMismatch), false),
        (.authFailed(.hostRejectedClientKey), false),
        (.authFailed(.quickTunnelApprovalDenied), false),
        (.unreachable(.timedOut), false)
    ])
    func onlyACloudflareReasonOffersTheSignIn(status: RouteDiagnosticStatus, offersSignIn: Bool) {
        let tunnel = RouteDiagnosticResult(route: .cloudflareNamedTunnel(hostname: "mac.example.com"), status: status)
        #expect(tunnel.cloudflareSignInHostname == (offersSignIn ? "mac.example.com" : nil))
        let lan = RouteDiagnosticResult(route: .localNetwork(host: "192.168.1.24", port: 47800), status: status)
        #expect(lan.cloudflareSignInHostname == nil)
    }

    @Test("After a wrong key, each place gives the same advice [control:wrong-key-advice]")
    func wrongKeyGivesOneAdvice() {
        let advice = "Another Mac answers at this address, or the two Vetro apps do not match. "
            + "Update both apps, then open Devices in Vetro on the Mac and look for this device."
        let wrongKey = NetworkAdapterError.noise(.authenticationFailed)
        let quickAction = OSSurfacePowerDialogCopy.message(for: .failed(.anotherMac), action: .lock, hostName: "Mac")

        #expect(RouteDiagnosticStatus.authFailed(.hostIdentityMismatch).localizedDetail?.key == advice)
        #expect(ConnectionProblem.text(of: wrongKey).key == advice)
        #expect(quickAction.key == advice)
    }

    @Test("For a Mac that did not answer, a quick action names the Local Network setting [control:quick-nearby-text]")
    func silentMacNamesTheSetting() {
        let text = OSSurfacePowerDialogCopy.message(for: .failed(.unreachable), action: .lock, hostName: "Studio Mac")
        #expect(String(localized: text) == "Studio Mac didn’t answer. Make sure it’s awake and on the network, "
            + "and allow Local Network for Vetro in the Settings app.")
    }
}
