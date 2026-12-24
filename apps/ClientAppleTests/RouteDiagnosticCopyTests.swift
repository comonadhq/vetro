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
        let unreachableReasons: [RouteUnreachableReason] = [
            .tailnetNodeNotRunning,
            .hostResolutionFailed(host: "mac.local"),
            .timedOut,
            .dualWSSProberNotConfigured,
            .tailscaleLocalAPIUnavailable(detail: "socket closed"),
            .hostBusy,
            .differentAppVersion,
            .connectionFailed(detail: "ECONNREFUSED"),
            .connectionClosedBeforeHandshake,
            .cloudflareJWKSUnavailable(detail: "offline"),
            .quickTunnelDisabled,
            .quickTunnelExpired,
            .dualWSSMediaLaneFailed(detail: "EOF"),
            .cloudflaredUnavailable(detail: "missing"),
            .transportError(detail: "broken pipe")
        ]
        var statuses: [RouteDiagnosticStatus] = [
            .reachable(latencyMs: 12),
            .authFailed(.hostRejectedClientKey),
            .authFailed(.hostIdentityMismatch),
            .authFailed(.cloudflareAccessSignInRequired),
            .authFailed(.cloudflareAccessDenied),
            .authFailed(.quickTunnelApprovalDenied),
            .peerDeniedByHost(detail: "not on allowlist")
        ]
        statuses.append(contentsOf: unreachableReasons.map { .unreachable($0) })

        let routeKeys = routes.flatMap { [$0.localizedDisplayName.key, $0.localizedShortBadge.key] }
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

        #expect(frCheckSignIn == "La connexion à Cloudflare Access est requise.")
        #expect(frCheckDenied == "La politique Cloudflare Access a refusé l’accès.")
        #expect(frPairingSignIn == "La connexion à Cloudflare Access est requise pour mac.example.com.")
        #expect(frPairingDenied == "La politique Cloudflare Access a refusé l’accès à mac.example.com.")
    }

    @Test("Host RevokeSessionReason maps to localized client text [control:client-route-and-revoke-copy]")
    func revokeReasonsMapToExactLocalizedMessages() {
        let expected: [(RevokeSessionReason, String)] = [
            (.peerRevoked, "This Mac revoked access for this device. Pair again to reconnect."),
            (.hostSleeping, "This Mac went to sleep."),
            (.hostStopped, "This Mac stopped hosting."),
            (.sessionPreempted, "Another Session replaced this connection."),
            (.policyDenied, "Access was denied by this Mac's policy."),
            (.hostUpdating, "Vetro for Mac is restarting to finish an update.")
        ]
        #expect(expected.count == RevokeSessionReason.allCases.count)
        for (reason, key) in expected {
            #expect(reason.clientMessage.key == key)
            #expect(String(localized: reason.clientMessage) == key)
        }
    }
}
