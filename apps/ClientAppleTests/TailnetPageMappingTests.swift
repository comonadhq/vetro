import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@Suite("Tailscale Page and Reach Mapping")
struct TailnetPageMappingTests {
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
                    "A tailnet admin must approve this device.",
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
                    "LAN only",
                    "Studio Mac has no tailnet route. To add one, open Pair Device in Vetro for Mac Settings "
                        + "on the Mac and scan its code."
                )
            ),
            (
                .upgrade(.extraHost),
                summary(
                    "Upgrade",
                    "Free includes 1 Mac on the local network or Tailscale. Vetro Personal adds unlimited Macs.",
                    .upgrade(.extraHost)
                )
            ),
            (.turnOn, summary("Turn On", "Remote access is off on this device.", .turnOn)),
            (.signIn, summary("Sign in", "Sign in once on this device to join the tailnet of Studio Mac.", .signIn)),
            (.renew, summary("Expired", renewLine, .renew)),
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
                    "A tailnet admin must approve this device.",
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
                    "Signed in to your tailnet",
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
                    "The tailnet state on this device does not open. Sign in again.",
                    .signInAgain,
                    tone: .attention
                )
            ),
            (
                .failed(.library(code: 7)),
                page(
                    "Offline",
                    "Remote access stopped",
                    "The tailnet node stopped. Try again.",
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

        #expect(String(localized: tailnetDeviceNameFooter(savedName: savedName, returnedName: returned)) == footer)
    }
}
