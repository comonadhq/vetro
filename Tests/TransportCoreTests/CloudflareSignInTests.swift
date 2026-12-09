import Foundation
import Testing
import TransportCore

@Suite("Cloudflare Sign-In Core")
struct CloudflareSignInTests {
    @Test(
        "Sign-in URL parser accepts only pinned dash.cloudflare.com argotunnel URLs [control:cf-login-url-pinned]",
        arguments: [
            (
                "https://dash.cloudflare.com/argotunnel?aud=&callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc",
                true
            ),
            ("http://dash.cloudflare.com/argotunnel?callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc", false),
            (
                "https://user@dash.cloudflare.com/argotunnel?callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc",
                false
            ),
            (
                "https://dash.cloudflare.com:443/argotunnel?callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc",
                false
            ),
            (
                "https://dash.cloudflare.com.evil.example/argotunnel?callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc",
                false
            ),
            ("https://dash.cloudflare.com/other?callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc", false),
            (
                "https://dash.cloudflare.com/argotunnel?callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc#frag",
                false
            ),
            ("https://dash.cloudflare.com/argotunnel", false),
            ("https://dash.cloudflare.com/argotunnel?foo=bar", false),
            (
                "https://d\u{0430}sh.cloudflare.com/argotunnel?callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc",
                false
            )
        ] as [(String, Bool)]
    )
    func signInURLParserPinsHostPathAndScheme(raw: String, shouldAccept: Bool) {
        let result = parseCloudflaredSignInURL(raw)
        switch (result, shouldAccept) {
        case let (.success(url), true):
            #expect(url.absoluteString == raw)
        case (.failure, false):
            break
        default:
            Issue.record("Unexpected result \(result) for \(raw)")
        }
    }

    @Test("Sign-in URL extractor finds pinned URL in cloudflared login output and ignores lookalikes")
    func signInURLExtractorReadsOutputLines() {
        let valid = "https://dash.cloudflare.com/argotunnel?aud=&callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Ftok1"
        let line = "Please open the following URL: \(valid)   "
        #expect(extractCloudflaredSignInURL(fromOutputLine: line)?.absoluteString == valid)
        #expect(extractCloudflaredSignInURL(fromOutputLine: "https://evil.example/argotunnel?callback=x") == nil)
        #expect(extractCloudflaredSignInURL(fromOutputLine: "A browser window should have opened:") == nil)
    }

    @Test("Origin cert PEM parser decodes zone, account, token, and optional X.509 DER while redacting token")
    func originCertParserDecodesAndRedactsSecret() throws {
        let payloadJSON = """
        {"zoneID":"zone-123","accountID":"acct-456","apiToken":"super-secret-api-token","endpoint":"argotunnel"}
        """
        let tokenB64 = Data(payloadJSON.utf8).base64EncodedString()
        let certDER = Data([0x30, 0x82, 0x01, 0x0A, 0x01, 0x02])
        let pem = """
        -----BEGIN CERTIFICATE-----
        \(certDER.base64EncodedString())
        -----END CERTIFICATE-----
        -----BEGIN ARGO TUNNEL TOKEN-----
        \(tokenB64)
        -----END ARGO TUNNEL TOKEN-----
        """

        let parsed = try parseOriginCertPEM(pem).get()
        #expect(parsed.zoneID == "zone-123")
        #expect(parsed.accountID == "acct-456")
        #expect(parsed.apiToken == "super-secret-api-token")
        #expect(parsed.endpoint == "argotunnel")
        #expect(parsed.originCertificateDER == certDER)
        #expect(!String(describing: parsed).contains("super-secret-api-token"))
        #expect(!String(reflecting: parsed).contains("super-secret-api-token"))
    }

    @Test("Origin cert PEM parser rejects missing block, bad base64, and blank fields")
    func originCertParserRejectsInvalidInputs() {
        #expect(parseOriginCertPEM("no token here") == .failure(.missingTokenBlock))

        let badB64 = """
        -----BEGIN ARGO TUNNEL TOKEN-----
        !!!not-base64!!!
        -----END ARGO TUNNEL TOKEN-----
        """
        #expect(parseOriginCertPEM(badB64) == .failure(.invalidBase64))

        let missingToken = Data(#"{"zoneID":"z","accountID":"a","apiToken":"  "}"#.utf8).base64EncodedString()
        let blankFieldPEM = """
        -----BEGIN ARGO TUNNEL TOKEN-----
        \(missingToken)
        -----END ARGO TUNNEL TOKEN-----
        """
        #expect(parseOriginCertPEM(blankFieldPEM) == .failure(.missingField("apiToken")))
    }

    @Test("Tunnel credentials validate UUID and 32-byte secret, round-trip JSON, and redact secret")
    func tunnelCredentialsValidateRoundTripAndRedact() throws {
        let secret = Data(repeating: 0x42, count: 32).base64EncodedString()
        let rawJSON = """
        {"AccountTag":"0123456789abcdef","TunnelSecret":"\(secret)","TunnelID":"11111111-2222-3333-4444-555555555555"}
        """
        let creds = try CloudflareTunnelCredentials.decode(from: Data(rawJSON.utf8)).get()
        #expect(creds.accountTag == "0123456789abcdef")
        #expect(creds.tunnelID == "11111111-2222-3333-4444-555555555555")
        #expect(creds.tunnelSecret == secret)
        #expect(!String(describing: creds).contains(secret))

        let encoded = try creds.encodedJSONString()
        let roundTripped = try CloudflareTunnelCredentials.decode(from: Data(encoded.utf8)).get()
        #expect(roundTripped == creds)

        let shortSecret = Data(repeating: 0x01, count: 16).base64EncodedString()
        let shortJSON = """
        {"AccountTag":"0123","TunnelSecret":"\(shortSecret)","TunnelID":"11111111-2222-3333-4444-555555555555"}
        """
        #expect(
            CloudflareTunnelCredentials.decode(from: Data(shortJSON.utf8))
                == .failure(.missingField("TunnelSecret"))
        )
    }

    @Test("Tunnel name, hostname, and ingress YAML normalize labels and reject unsafe hostnames")
    func tunnelNameHostnameAndIngressYAML() throws {
        let name = CloudflareTunnelName.vetroTunnel(deviceName: "Alex's MacBook Pro (M4)")
        #expect(name.rawValue == "alex-s-macbook-pro-m4-vetro")

        let fallback = CloudflareTunnelName.vetroTunnel(deviceName: "!!!")
        #expect(fallback.rawValue == "mac-vetro")

        let hostname = try #require(CloudflareHostname.make(subdomain: name, zone: "Example.COM."))
        #expect(hostname.rawValue == "alex-s-macbook-pro-m4-vetro.example.com")
        #expect(hostname.transportRoute == .cloudflareNamedTunnel(hostname: "alex-s-macbook-pro-m4-vetro.example.com"))

        #expect(CloudflareHostname(validating: "singlelabel") == nil)
        #expect(CloudflareHostname(validating: "bad host.example.com") == nil)
        #expect(CloudflareHostname(validating: "mac.example.com:443") == nil)

        let yaml = renderCloudflaredIngressYAML(hostname: hostname, loopbackPort: 41779)
        #expect(
            yaml == """
            ingress:
              - hostname: alex-s-macbook-pro-m4-vetro.example.com
                service: http://127.0.0.1:41779
              - service: http_status:404
            """
        )
    }

    @Test("Cloudflare setup step maps every sign-in state to plain copy and expected actions")
    func cloudflareSetupStepCoversEveryState() throws {
        let url = try #require(
            URL(
                string: "https://dash.cloudflare.com/argotunnel?callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc"
            )
        )
        let runningNoAccess = CloudflareManagedTunnelSummary(
            tunnelID: "11111111-2222-3333-4444-555555555555",
            tunnelName: "studio-mac-vetro",
            hostname: "studio-mac-vetro.example.com",
            zoneName: "example.com",
            accessConfigured: false,
            accessCapability: .manualDashboardSetupRequired(httpStatus: 403, apiCode: 9109)
        )
        let runningWithAccess = CloudflareManagedTunnelSummary(
            tunnelID: runningNoAccess.tunnelID,
            tunnelName: runningNoAccess.tunnelName,
            hostname: runningNoAccess.hostname,
            zoneName: runningNoAccess.zoneName,
            accessConfigured: true,
            accessCapability: .manualDashboardSetupRequired(httpStatus: 403, apiCode: 9109)
        )

        #expect(cloudflareSetupStep(for: .signedOut) == CloudflareSetupStep(
            line: "Uses your own domain",
            primaryAction: .signIn,
            secondaryAction: nil,
            showsProgress: false
        ))
        #expect(cloudflareSetupStep(for: .awaitingBrowserSignIn(signInURL: url)) == CloudflareSetupStep(
            line: "Finish sign-in in your browser",
            primaryAction: .openBrowser(url),
            secondaryAction: .cancel,
            showsProgress: true
        ))
        #expect(cloudflareSetupStep(for: .provisioningTunnel) == CloudflareSetupStep(
            line: "Creating tunnel and DNS route",
            primaryAction: nil,
            secondaryAction: .cancel,
            showsProgress: true
        ))
        #expect(cloudflareSetupStep(for: .running(runningNoAccess)) == CloudflareSetupStep(
            line: "Tunnel ready · Add Access policy",
            primaryAction: nil,
            secondaryAction: .signOut,
            showsProgress: false
        ))
        #expect(cloudflareSetupStep(for: .running(runningWithAccess)) == CloudflareSetupStep(
            line: "Signed in · studio-mac-vetro.example.com",
            primaryAction: nil,
            secondaryAction: .signOut,
            showsProgress: false
        ))
        #expect(cloudflareSetupStep(for: .failed(.dnsRouteFailed)).primaryAction == .retry)
    }
}
