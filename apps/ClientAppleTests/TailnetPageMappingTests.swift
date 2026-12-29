import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@Suite("Tailscale Page and Reach Mapping")
struct TailnetPageMappingTests {
    @MainActor
    @Test("A path needs a fresh report for this peer and two lanes require a reachable tunnel")
    func lightGuides() throws {
        let now = Date.now
        let id = try TailnetStableNodeID(validating: "nMini2CNTRL")
        let name = "mini-vetro.tail1a2b3.ts.net"
        let tailnet = try TransportRoute.tailnet(TailnetRoute(magicDNSName: name))
        let host = Self.host("Mini", route: tailnet.canonicalString, stableNodeID: id.rawValue)
        let store = ApprovalFixture.makeConnectedStore()
        for path in [TailnetPeerPath.direct, .peerRelay, .relay, .idle, .offline] {
            store.tailnetStatus = try TailnetStatusSnapshot(
                node: Self.node(),
                homeRelayRegion: "lhr",
                peers: [TailnetPeerSnapshot(stableNodeID: id, dnsName: name, path: path)],
                readAt: now
            )
            let guide = store.routeGuide(tailnet, for: host)
            #expect(!guide.dual)
            #expect(guide.path(at: now) == (path == .idle || path == .offline ? nil : path))
            #expect(guide.path(at: now.addingTimeInterval(11)) == nil)
            #expect(guide.path(at: now.addingTimeInterval(-5)) == nil)
            let other = Self.host("Other", route: tailnet.canonicalString, stableNodeID: "nOther3CNTRL")
            #expect(store.routeGuide(tailnet, for: other).path(at: now) == nil)
        }
        for route in [
            TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com"),
            .cloudflareQuickTunnel(hostname: "sample.trycloudflare.com")
        ] {
            let success = RouteDiagnosticResult(route: route, status: .reachable(latencyMs: 2))
            let failure = RouteDiagnosticResult(route: route, status: .unreachable(.dualWSSMediaLaneFailed(detail: "")))
            #expect(store.routeGuide(success, for: host)?.dual == true)
            #expect(store.routeGuide(failure, for: host) == nil)
        }
    }

    struct ExpectedReachSummary: Equatable, Sendable {
        let word: String
        let line: String
        let action: TailnetJoinAction?
    }

    struct ExpectedPageStatus: Equatable, Sendable {
        let tone: TailnetPageStatusTone
        let word: String
        let title: String
        let line: String
        let action: TailnetJoinAction?
        let showsProgress: Bool
    }

    @Test("Each reach case gives one Host row word, one reach line and one action")
    func eachReachCaseGivesOneWordLineAndAction() throws {
        for (reach, expected) in try Self.reachRows() {
            let actual = TailnetReachSummary(reach: reach, hostName: "Studio Mac")
            #expect(Self.rendered(actual) == expected, "\(reach)")
        }
    }

    @Test("Each Client node state and the switch off give one page word and one page action")
    func eachNodeStateGivesOnePageAction() throws {
        #expect(Self.rendered(TailnetPageStatus(isRemoteAccessOn: false, node: .stopped)) == Self.page(
            "Off",
            "Remote access is off",
            "Turn on remote access to reach your Macs from anywhere.",
            .turnOn
        ))
        for (node, expected) in try Self.pageRows() {
            let actual = TailnetPageStatus(isRemoteAccessOn: true, node: node)
            #expect(Self.rendered(actual) == expected, "\(node)")
        }
    }

    @Test(
        "A reach card that waits 15 s on a progress line names the reason and offers Retry",
        arguments: [
            (
                TailnetReach.findingRoute,
                true,
                summary(
                    "Finding a route",
                    "Studio Mac did not answer through Tailscale. Make sure that Vetro runs on it.",
                    .retry
                )
            ),
            (
                .contactingTailscale,
                true,
                summary("Finding a route", "Tailscale did not answer. Check the network.", .retry)
            ),
            (.ready, true, summary("Ready", "Ready on Wi-Fi and cellular"))
        ]
    )
    func reachCardStall(reach: TailnetReach, isStalled: Bool, expected: ExpectedReachSummary) {
        let actual = TailnetReachSummary(reach: reach, hostName: "Studio Mac", isStalled: isStalled)
        #expect(Self.rendered(actual) == expected)
    }

    @Test(
        "A Tailscale page that waits 15 s on Contacting Tailscale names the reason and offers Retry",
        arguments: [
            (
                TailnetNodeState.starting,
                page("Connecting", "Contacting Tailscale", "Tailscale did not answer. Check the network.", .retry)
            ),
            (
                .awaitingApproval,
                page(
                    "Waiting for approval",
                    "Waiting for approval",
                    "The owner of your Tailscale network must approve this device.",
                    .openAdminConsole,
                    tone: .attention
                )
            )
        ]
    )
    func pageStall(node: TailnetNodeState, expected: ExpectedPageStatus) {
        let actual = TailnetPageStatus(isRemoteAccessOn: true, node: node, isStalled: true)
        #expect(Self.rendered(actual) == expected)
    }

    @Test(
        "Connection rows come from the node status and show Never when the sign-in never expires",
        arguments: [
            (nil, TailnetPageRowValue.localized("Never")),
            (Date(timeIntervalSince1970: 1_811_808_000), .verbatim("1 Jun 2027"))
        ] as [(Date?, TailnetPageRowValue)]
    )
    func connectionRowsShowExpiryDateOrNever(keyExpiry: Date?, expiryValue: TailnetPageRowValue) throws {
        let snapshot = try TailnetStatusSnapshot(
            node: Self.node(keyExpiry: keyExpiry),
            homeRelayRegion: "lhr",
            peers: [],
            readAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let expiryFormat = Date.FormatStyle(
            date: .abbreviated,
            time: .omitted,
            locale: Locale(identifier: "en_GB"),
            timeZone: .gmt
        )

        #expect(tailnetConnectionRows(from: snapshot, expiryFormat: expiryFormat) == [
            TailnetPageRow(id: "address", title: "Address", value: .verbatim("100.80.12.20")),
            TailnetPageRow(id: "expiry", title: "Sign-in expires", value: expiryValue),
            TailnetPageRow(id: "relay", title: "Relay", value: .verbatim("lhr"))
        ])
    }

    @Test("A paired Host shows the node name and path of its peer by node ID, then by name, else Offline")
    func pairedHostRowsShowNodeNameAndPath() throws {
        let studioID = try TailnetStableNodeID(validating: "nStudio1CNTRL")
        let hosts = [
            Self.host("Studio Mac", route: "ts://studio-vetro.tail1a2b3.ts.net", stableNodeID: studioID.rawValue),
            Self.host("Mini", route: "ts://mini-vetro.tail1a2b3.ts.net", stableNodeID: nil),
            Self.host("Office Mac", route: "ts://office-vetro.tail1a2b3.ts.net", stableNodeID: "nOffice3CNTRL"),
            Self.host("Den Mac", route: "lan://192.168.1.30:54321", stableNodeID: nil)
        ]
        let snapshot = try TailnetStatusSnapshot(
            node: Self.node(),
            homeRelayRegion: "lhr",
            peers: [
                TailnetPeerSnapshot(
                    stableNodeID: studioID,
                    dnsName: "studio-2-vetro.tail1a2b3.ts.net.",
                    path: .direct
                ),
                TailnetPeerSnapshot(
                    stableNodeID: TailnetStableNodeID(validating: "nMini2CNTRL"),
                    dnsName: "mini-vetro.tail1a2b3.ts.net.",
                    path: .peerRelay
                )
            ],
            readAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let rows = tailnetPageHostRows(hosts: hosts, status: snapshot)

        #expect(rows.map(\.nodeName) == ["studio-2-vetro", "mini-vetro", "office-vetro"])
        #expect(rows.map(\.pathWord) == ["Direct", "Peer relay", "Offline"])
    }
}

private extension TailnetPageMappingTests {
    static let renewLine = "Renew sign-in to keep remote access. This device keeps its name and its pairings."

    static func reachRows() throws -> [(TailnetReach, ExpectedReachSummary)] {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        return [
            (
                .lanOnly,
                summary(
                    "Local Network Only",
                    "Studio Mac has no Tailscale address yet. Sign in to Tailscale in Vetro on the Mac, "
                        + "then connect on the same network or scan a new code in Pair Device."
                )
            ),
            (.turnOn, summary("Turn On", "Remote access is off on this device.", .turnOn)),
            (
                .signIn,
                summary(
                    "Sign in",
                    "Sign in one time on this device to use the Tailscale network of Studio Mac.",
                    .signIn
                )
            ),
            (.renew, summary("Expired", renewLine, .renew)),
            (
                .finishSignIn(signInURL),
                summary("Sign in", "Finish sign-in in the browser sheet.", .continueSignIn(signInURL))
            ),
            (
                .awaitingApproval,
                summary(
                    "Waiting for approval",
                    "Waiting for approval. The owner of your Tailscale network must approve this device.",
                    .openAdminConsole
                )
            ),
            (.contactingTailscale, summary("Finding a route", "Contacting Tailscale")),
            (.findingRoute, summary("Finding a route", "Finding a route")),
            (.offline, summary("Offline", "Studio Mac is offline in Tailscale. Make sure that it is awake.", .retry)),
            (
                .failed(.route(reason: "The Mac did not answer in time. Make sure that it is awake.")),
                summary("Route failed", "The Mac did not answer in time. Make sure that it is awake.", .retry)
            ),
            (
                .failed(.node(.controlUnreachable)),
                summary("Offline", "Tailscale did not answer. Check the network.", .retry)
            ),
            (
                .failed(.node(.stateUnreadable)),
                summary("Offline", "This device cannot read its Tailscale sign-in. Sign in again.", .signInAgain)
            ),
            (
                .failed(.node(.library(code: 7))),
                summary("Offline", "Tailscale stopped on this device. Try again.", .retry)
            ),
            (.ready, summary("Ready", "Ready on Wi-Fi and cellular")),
            (.connected, summary("Connected", "Connected with Tailscale"))
        ] + wrongAccountRows()
    }

    static func wrongAccountRows() -> [(TailnetReach, ExpectedReachSummary)] {
        let mismatch = TailnetAccountMismatch(
            nodeLoginName: "sam@example.com",
            nodeTailnet: "tail9z9z9.ts.net",
            hostSignerLoginName: "alex@example.com",
            hostTailnet: "tail1a2b3.ts.net"
        )
        return [
            (
                .wrongAccount(mismatch),
                summary(
                    "Sign in",
                    "This device uses sam@example.com on tail9z9z9.ts.net. "
                        + "Studio Mac uses alex@example.com on tail1a2b3.ts.net.",
                    .useAnotherAccount
                )
            ),
            (
                .wrongAccount(TailnetAccountMismatch(
                    nodeLoginName: "sam@example.com",
                    nodeTailnet: "tail9z9z9.ts.net",
                    hostSignerLoginName: nil,
                    hostTailnet: "tail1a2b3.ts.net"
                )),
                summary(
                    "Sign in",
                    "This device uses sam@example.com on tail9z9z9.ts.net. Studio Mac is on tail1a2b3.ts.net.",
                    .useAnotherAccount
                )
            )
        ]
    }

    static func pageRows() throws -> [(TailnetNodeState, ExpectedPageStatus)] {
        try signedOutPageRows() + activeAndFailedPageRows()
    }

    static func signedOutPageRows() throws -> [(TailnetNodeState, ExpectedPageStatus)] {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let signIn = page(
            "Signed out",
            "Sign in to your tailnet",
            "Sign in once on this device. Vetro then reaches your paired Macs from anywhere.",
            .signIn
        )
        let renew = page("Expired", "Sign-in expired", renewLine, .renew, tone: .attention)
        return [
            (.stopped, signIn),
            (.signedOut(.notSignedIn), signIn),
            (.signedOut(.keyExpired), renew),
            (.awaitingLogin(signInURL, reason: .keyExpired), renew),
            (
                .awaitingLogin(signInURL, reason: .notSignedIn),
                page("Signed out", "Finish sign-in", "Finish sign-in in the browser sheet.", .continueSignIn(signInURL))
            ),
            (
                .awaitingApproval,
                page(
                    "Waiting for approval",
                    "Waiting for approval",
                    "The owner of your Tailscale network must approve this device.",
                    .openAdminConsole,
                    tone: .attention
                )
            )
        ]
    }

    static func activeAndFailedPageRows() throws -> [(TailnetNodeState, ExpectedPageStatus)] {
        try [
            (
                .starting,
                page("Connecting", "Contacting Tailscale", "This can take a few seconds.", nil, showsProgress: true)
            ),
            (
                .running(node()),
                page(
                    "Connected",
                    "Signed in to Tailscale",
                    "alex@example.com on tail1a2b3.ts.net",
                    nil,
                    tone: .connected
                )
            ),
            (
                .failed(.controlUnreachable),
                page(
                    "Offline",
                    "Remote access stopped",
                    "Tailscale did not answer. Check the network.",
                    .retry,
                    tone: .attention
                )
            ),
            (
                .failed(.stateUnreadable),
                page(
                    "Offline",
                    "Remote access stopped",
                    "This device cannot read its Tailscale sign-in. Sign in again.",
                    .signInAgain,
                    tone: .attention
                )
            ),
            (
                .failed(.library(code: 7)),
                page(
                    "Offline",
                    "Remote access stopped",
                    "Tailscale stopped on this device. Try again.",
                    .retry,
                    tone: .attention
                )
            )
        ]
    }

    static func rendered(_ summary: TailnetReachSummary) -> ExpectedReachSummary {
        ExpectedReachSummary(
            word: String(localized: summary.word),
            line: String(localized: summary.line),
            action: summary.action
        )
    }

    static func rendered(_ status: TailnetPageStatus) -> ExpectedPageStatus {
        ExpectedPageStatus(
            tone: status.tone,
            word: String(localized: status.word),
            title: String(localized: status.title),
            line: String(localized: status.line),
            action: status.action,
            showsProgress: status.showsProgress
        )
    }

    static func summary(
        _ word: String,
        _ line: String,
        _ action: TailnetJoinAction? = nil
    ) -> ExpectedReachSummary {
        ExpectedReachSummary(word: word, line: line, action: action)
    }

    static func page(
        _ word: String,
        _ title: String,
        _ line: String,
        _ action: TailnetJoinAction?,
        showsProgress: Bool = false,
        tone: TailnetPageStatusTone = .neutral
    ) -> ExpectedPageStatus {
        ExpectedPageStatus(
            tone: tone,
            word: word,
            title: title,
            line: line,
            action: action,
            showsProgress: showsProgress
        )
    }

    static func node(keyExpiry: Date? = nil) throws -> TailnetSelf {
        try TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: "nPhone1CNTRL"),
            nodeName: TailnetNodeName(validating: "iphone-17-pro-vetro"),
            account: TailnetAccount(
                loginName: "alex@example.com",
                tailnetName: "example.com",
                magicDNSSuffix: "tail1a2b3.ts.net"
            ),
            addresses: ["fd7a:115c:a1e0::1", "100.80.12.20"],
            keyExpiry: keyExpiry
        )
    }

    static func host(_ name: String, route: String, stableNodeID: String?) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: name,
            endpoints: [route],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            stableNodeID: stableNodeID
        )
    }
}

extension TailnetPageMappingTests {
    @Test(
        "The device name footer names the admin console setting only for a returned name unlike the saved name",
        arguments: [
            (nil, "Tailscale shows this device as iphone-17-pro-vetro."),
            ("iphone-17-pro-vetro", "Tailscale shows this device as iphone-17-pro-vetro."),
            (
                "studio-phone-vetro",
                "The admin console keeps the name iphone-17-pro-vetro. "
                    + "Turn on \"Auto-generate from OS hostname\" there to use studio-phone-vetro."
            )
        ] as [(String?, String)]
    )
    func deviceNameFooterNamesTheAdminConsoleSetting(saved: String?, footer: String) throws {
        let returned = try TailnetNodeName(validating: "iphone-17-pro-vetro")
        let savedName = try saved.map { try TailnetNodeName(validating: $0) }

        #expect(String(localized: tailnetDeviceNameFooter(savedName: savedName, returnedName: returned)) == footer)
    }
}
