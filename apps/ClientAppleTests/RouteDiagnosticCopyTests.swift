import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@Suite("Route Diagnostic and Revoke Copy")
struct RouteDiagnosticCopyTests {
    @Test("Every route, badge and diagnostic detail key exists in Localizable.xcstrings")
    func routeAndDiagnosticKeysExistInLocalizableCatalog() throws {
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClientApple/Localizable.xcstrings")
        let catalog = try StringCatalogFile.load(from: catalogURL)

        let routes: [TransportRoute] = try [
            .localNetwork(host: "192.168.1.20", port: 54321),
            .tailnet(TailnetRoute(magicDNSName: "studio.tail1a2b3.ts.net")),
            .cloudflareNamedTunnel(hostname: "mac.example.com"),
            .cloudflareQuickTunnel(hostname: "try.example.com")
        ]
        let statuses = RouteDiagnosticStatus.samples(detail: "socket closed")

        let routeKeys = routes.map(\.localizedDisplayName.key)
        let badgeKeys = statuses.map(\.localizedBadgeTitle.key)
        let detailKeys = statuses.compactMap { $0.localizedDetail?.key }
        for key in routeKeys + badgeKeys + detailKeys {
            #expect(catalog.strings[key] != nil, "Missing Localizable.xcstrings entry for key: \(key)")
        }
    }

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
        #expect(String(localized: text) == "Studio Mac did not answer. Make sure that it is awake and on the network, "
            + "and allow Local Network for Vetro in the Settings app.")
    }

    @Test("Cloudflare Access failures produce complete localized sentences without English adapter detail")
    func cloudflareAccessFailuresOmitEnglishAdapterDetail() throws {
        let frLocale = Locale(identifier: "fr")

        var checkSignIn = try #require(
            RouteDiagnosticStatus.authFailed(.cloudflareAccessSignInRequired).localizedDetail
        )
        checkSignIn.locale = frLocale
        var checkDenied = try #require(
            RouteDiagnosticStatus.authFailed(.cloudflareAccessDenied).localizedDetail
        )
        checkDenied.locale = frLocale
        var pairingSignIn = ClientPairingError.cloudflareAccessRequired(
            hostname: "mac.example.com",
            reason: .signInRequired
        ).userMessage
        pairingSignIn.locale = frLocale
        var pairingDenied = ClientPairingError.cloudflareAccessRequired(
            hostname: "mac.example.com",
            reason: .policyDenied
        ).userMessage
        pairingDenied.locale = frLocale

        let frCheckSignIn = String(localized: checkSignIn)
        let frCheckDenied = String(localized: checkDenied)
        let frPairingSignIn = String(localized: pairingSignIn)
        let frPairingDenied = String(localized: pairingDenied)

        #expect(frCheckSignIn ==
            "Cloudflare demande une connexion. Ouvrez la connexion Cloudflare dans les détails du Mac.")
        #expect(frCheckDenied
            == "Cloudflare ne vous laisse pas entrer. Demandez l’accès au propriétaire de l’adresse.")
        #expect(frPairingSignIn
            == "Cloudflare demande une connexion pour mac.example.com. Connectez-vous, puis réessayez.")
        #expect(frPairingDenied == "Cloudflare ne vous laisse pas entrer sur mac.example.com. "
            + "Demandez l’accès au propriétaire de l’adresse.")
    }

    @Test("Each end of a Session has its own localized sentence [control:client-route-and-revoke-copy]")
    func eachEndHasItsOwnLocalizedSentence() throws {
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ClientApple/Localizable.xcstrings")
        let catalog = try StringCatalogFile.load(from: catalogURL)
        let ownTitles: [SessionEnd] = [
            .macSlept, .macAppClosed, .sharingOff, .macAppUpdates, .updateNotFinished, .accessRefused
        ]
        let titles = ownTitles.compactMap { $0.title(macName: "Studio Mac")?.key }
        let steps = (ownTitles + [.deviceDataUnavailable, .networkFailed, .signInNeeded]).flatMap { end in
            [WakeReach.fromHere, .onTheSameNetwork, .atTheMac].map { end.nextStep(wake: $0).key }
        }
        let waiting = FailoverStatus.waitingForNetwork(hostName: "Studio Mac")
        let lockedSteps = LockedMacStep.allCases.map(\.sentence.key)
        let actions: [SessionEndAction] = [
            .wake, .connect, .scanCode, .signInToCloudflare, .tailscale(.turnOn), .tailscale(.useAnotherAccount)
        ]
        let others: [String] = [
            waiting.titleText.key,
            waiting.detailText.key,
            SessionEndCardView.nextTry.key,
            LobbyMacRow.asleepLine.key
        ] + actions.map(\.title.key)

        #expect(Set(titles).count == ownTitles.count)
        for key in [titles, steps, lockedSteps, others].flatMap(\.self) {
            #expect(catalog.strings[key] != nil, "Missing Localizable.xcstrings entry for key: \(key)")
        }
    }
}
