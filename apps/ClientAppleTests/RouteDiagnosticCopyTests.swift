import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

extension RouteAuthFailureReason {
    var isEmpty: Bool {
        false
    }
}

@Suite("Route Diagnostic and Revoke Copy")
struct RouteDiagnosticCopyTests {
    @Test("Every TransportRoute maps to a localized display name and short badge")
    func transportRoutesHaveLocalizedDisplayNamesAndBadges() throws {
        let lan = TransportRoute.localNetwork(host: "192.168.1.20", port: 54321)
        let tailnet = try TransportRoute.tailnet(TailnetRoute(magicDNSName: "studio.tail1a2b3.ts.net"))
        let cfNamed = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let cfQuick = TransportRoute.cloudflareQuickTunnel(hostname: "try.example.com")

        #expect(lan.localizedDisplayName.key == "Local Network")
        #expect(lan.localizedShortBadge.key == "LAN")
        #expect(tailnet.localizedDisplayName.key == "Tailscale")
        #expect(tailnet.localizedShortBadge.key == "Tailscale")
        #expect(cfNamed.localizedDisplayName.key == "Cloudflare Tunnel")
        #expect(cfNamed.localizedShortBadge.key == "Cloudflare")
        #expect(cfQuick.localizedDisplayName.key == "Quick Tunnel")
        #expect(cfQuick.localizedShortBadge.key == "Quick Tunnel")
    }

    @Test("Every RouteDiagnosticStatus maps to exact localized badge and detail keys")
    func routeDiagnosticStatusesMapToExactLocalizedKeys() {
        #expect(RouteDiagnosticStatus.reachable(latencyMs: 12).localizedBadgeTitle.key == "Reachable · %lld ms")
        #expect(RouteDiagnosticStatus.reachable(latencyMs: 12).localizedDetail == nil)

        #expect(RouteDiagnosticStatus.tierRestricted(.extraHost).localizedBadgeTitle.key == "Personal")
        #expect(
            RouteDiagnosticStatus.tierRestricted(.extraHost).localizedDetail?.key
                == "Free includes Tailscale for 1 Mac. Vetro Personal unlocks it for this Mac."
        )
        #expect(
            RouteDiagnosticStatus.tierRestricted(.cloudflareTunnel).localizedDetail?.key
                == "Vetro Personal unlocks your own Cloudflare Tunnel. Local network stays available."
        )

        #expect(RouteDiagnosticStatus.authFailed(.hostRejectedClientKey).localizedBadgeTitle.key == "Auth Failed")
        #expect(
            RouteDiagnosticStatus.authFailed(.hostRejectedClientKey).localizedDetail?.key
                == "Host rejected this Client key. Re-pair if this device was revoked."
        )
        #expect(
            RouteDiagnosticStatus.authFailed(.cloudflareAccessSignInRequired).localizedDetail?.key
                == "Cloudflare Access sign-in is required."
        )
        #expect(
            RouteDiagnosticStatus.authFailed(.cloudflareAccessDenied).localizedDetail?.key
                == "Cloudflare Access policy denied access."
        )
        #expect(
            RouteDiagnosticStatus.authFailed(.quickTunnelApprovalDenied).localizedDetail?.key
                == "Host denied Quick Tunnel Pairing approval."
        )

        #expect(RouteDiagnosticStatus.peerDeniedByHost(detail: "not on allowlist").localizedBadgeTitle.key == "Denied")
        #expect(
            RouteDiagnosticStatus.peerDeniedByHost(detail: "not on allowlist").localizedDetail?.key
                == "Tailscale access denied: %@"
        )
    }

    @Test("Every RouteUnreachableReason maps to an exact localized detail key")
    func unreachableReasonsMapToExactLocalizedKeys() {
        let cases: [(RouteUnreachableReason, String)] = [
            (.tailnetNodeNotRunning, "The tailnet node of this device is not running."),
            (.hostResolutionFailed(host: "mac.local"), "Could not resolve host %@."),
            (.timedOut, "Connection timed out."),
            (.dualWSSProberNotConfigured, "Dual-WSS prober is not configured."),
            (.tailscaleLocalAPIUnavailable(detail: "socket closed"), "Tailscale LocalAPI unavailable: %@"),
            (.hostBusy, "Host is busy with another active Client."),
            (.connectionFailed(detail: "ECONNREFUSED"), "Connection failed: %@"),
            (.connectionClosedBeforeHandshake, "Connection closed before handshake completed."),
            (.cloudflareJWKSUnavailable(detail: "offline"), "Cloudflare Access JWKS unavailable: %@"),
            (.quickTunnelDisabled, "Host Quick Tunnel is turned off."),
            (.quickTunnelExpired, "Host Quick Tunnel session expired."),
            (.dualWSSMediaLaneFailed(detail: "EOF"), "Dual-WSS media lane failed: %@"),
            (.cloudflaredUnavailable(detail: "missing"), "cloudflared unavailable: %@"),
            (.transportError(detail: "broken pipe"), "Transport error: %@")
        ]
        for (reason, expectedKey) in cases {
            #expect(RouteDiagnosticStatus.unreachable(reason).localizedBadgeTitle.key == "Unreachable")
            #expect(RouteDiagnosticStatus.unreachable(reason).localizedDetail?.key == expectedKey)
        }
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
