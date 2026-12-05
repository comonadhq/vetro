import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@Suite("Tailscale Page and Reach Mapping")
struct TailnetPageMappingTests {
    @Test("Each reach case gives one Host row word, one reach line and one action")
    func eachReachCaseGivesOneWordLineAndAction() throws {
        for (reach, expected) in try Self.reachRows() {
            #expect(TailnetReachSummary(reach: reach, hostName: "Studio Mac") == expected, "\(reach)")
        }
    }

    @Test("Each Client node state, the switch off and Free give one page word and one page action")
    func eachNodeStateGivesOnePageAction() throws {
        let running = try TailnetNodeState.running(Self.node())
        #expect(TailnetPageStatus(tier: .free, isRemoteAccessOn: true, node: running) == Self.page(
            "Upgrade",
            "Remote access needs Vetro Personal",
            "Reach your Macs from anywhere through your own tailnet. The local network pairing stays.",
            .upgrade
        ))
        #expect(TailnetPageStatus(tier: .personal, isRemoteAccessOn: false, node: .stopped) == Self.page(
            "Off",
            "Remote access is off",
            "Turn on remote access to reach your Macs from anywhere.",
            .turnOn
        ))
        for (node, expected) in try Self.pageRows() {
            #expect(TailnetPageStatus(tier: .personal, isRemoteAccessOn: true, node: node) == expected, "\(node)")
        }
    }

    @Test(
        "A reach card that waits 15 s on a progress line names the reason and offers Retry",
        arguments: [
            (TailnetReach.findingRoute, false, summary("Finding a route", "Finding a route")),
            (
                .findingRoute,
                true,
                summary(
                    "Finding a route",
                    "Studio Mac did not answer on the tailnet. Make sure Vetro runs on it.",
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
    func reachCardStall(reach: TailnetReach, isStalled: Bool, expected: TailnetReachSummary) {
        #expect(TailnetReachSummary(reach: reach, hostName: "Studio Mac", isStalled: isStalled) == expected)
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
                    "A tailnet admin must approve this device.",
                    .openAdminConsole
                )
            )
        ]
    )
    func pageStall(node: TailnetNodeState, expected: TailnetPageStatus) {
        #expect(TailnetPageStatus(tier: .personal, isRemoteAccessOn: true, node: node, isStalled: true) == expected)
    }

    @Test(
        "Connection rows come from the node status and show Never when the sign-in never expires",
        arguments: [
            (nil, "Never"),
            (Date(timeIntervalSince1970: 1_811_808_000), "1 Jun 2027")
        ] as [(Date?, String)]
    )
    func connectionRowsShowExpiryDateOrNever(keyExpiry: Date?, expiryText: String) throws {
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
            TailnetPageRow(title: "Address", value: "100.80.12.20"),
            TailnetPageRow(title: "Sign-in expires", value: expiryText),
            TailnetPageRow(title: "Relay", value: "lhr")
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

    private static func reachRows() throws -> [(TailnetReach, TailnetReachSummary)] {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        return [
            (.lanOnly, summary("LAN only", "Studio Mac has no tailnet route. Scan its Remote Setup code to add one.")),
            (
                .upgrade,
                summary("Upgrade", "Vetro Personal adds remote access. The local network pairing stays.", .upgrade)
            ),
            (.turnOn, summary("Turn On", "Remote access is off on this device.", .turnOn)),
            (.signIn, summary("Sign in", "Sign in once on this device to join the tailnet of Studio Mac.", .signIn)),
            (
                .finishSignIn(signInURL),
                summary("Sign in", "Finish sign-in in the browser sheet.", .continueSignIn(signInURL))
            ),
            (
                .awaitingApproval,
                summary(
                    "Waiting for approval",
                    "Waiting for approval. A tailnet admin must approve this device.",
                    .openAdminConsole
                )
            ),
            (.contactingTailscale, summary("Finding a route", "Contacting Tailscale")),
            (.findingRoute, summary("Finding a route", "Finding a route")),
            (.offline, summary("Offline", "Studio Mac is offline on the tailnet.", .retry)),
            (
                .failed(.route(reason: "Connection timed out.")),
                summary("Route failed", "Connection timed out.", .retry)
            ),
            (
                .failed(.node(.controlUnreachable)),
                summary("Offline", "Tailscale did not answer. Check the network.", .retry)
            ),
            (
                .failed(.node(.stateUnreadable)),
                summary("Offline", "The tailnet state on this device does not open. Sign in again.", .signInAgain)
            ),
            (.failed(.node(.library(code: 7))), summary("Offline", "The tailnet node stopped. Try again.", .retry)),
            (.ready, summary("Ready", "Ready on Wi-Fi and cellular")),
            (.connected, summary("Connected", "Connected over the tailnet"))
        ] + wrongAccountRows()
    }

    private static func wrongAccountRows() -> [(TailnetReach, TailnetReachSummary)] {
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

    private static func pageRows() throws -> [(TailnetNodeState, TailnetPageStatus)] {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let signIn = page(
            "Signed out",
            "Sign in to your tailnet",
            "Sign in once on this device. Vetro then reaches your paired Macs from anywhere.",
            .signIn
        )
        let renew = page(
            "Expired",
            "Sign-in expired",
            "Renew sign-in to keep remote access. This device keeps its name and its pairings.",
            .renew
        )
        return try [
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
                    "A tailnet admin must approve this device.",
                    .openAdminConsole
                )
            ),
            (
                .starting,
                page("Connecting", "Contacting Tailscale", "This can take a few seconds.", nil, showsProgress: true)
            ),
            (
                .running(node()),
                page("Connected", "Signed in to your tailnet", "alex@example.com on tail1a2b3.ts.net", nil)
            ),
            (
                .failed(.controlUnreachable),
                page("Offline", "Remote access stopped", "Tailscale did not answer. Check the network.", .retry)
            ),
            (
                .failed(.stateUnreadable),
                page(
                    "Offline",
                    "Remote access stopped",
                    "The tailnet state on this device does not open. Sign in again.",
                    .signInAgain
                )
            ),
            (
                .failed(.library(code: 7)),
                page("Offline", "Remote access stopped", "The tailnet node stopped. Try again.", .retry)
            )
        ]
    }

    private static func summary(
        _ word: String,
        _ line: String,
        _ action: TailnetJoinAction? = nil
    ) -> TailnetReachSummary {
        TailnetReachSummary(word: word, line: line, action: action)
    }

    private static func page(
        _ word: String,
        _ title: String,
        _ line: String,
        _ action: TailnetJoinAction?,
        showsProgress: Bool = false
    ) -> TailnetPageStatus {
        TailnetPageStatus(word: word, title: title, line: line, action: action, showsProgress: showsProgress)
    }

    private static func node(keyExpiry: Date? = nil) throws -> TailnetSelf {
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

    private static func host(_ name: String, route: String, stableNodeID: String?) -> PairedHostRecord {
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
            (nil, "Your tailnet shows this device as iphone-17-pro-vetro."),
            ("iphone-17-pro-vetro", "Your tailnet shows this device as iphone-17-pro-vetro."),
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

        #expect(tailnetDeviceNameFooter(savedName: savedName, returnedName: returned) == footer)
    }
}
