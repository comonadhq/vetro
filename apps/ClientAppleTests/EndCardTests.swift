import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroClient

private let noAnswerInTime =
    "The Mac did not answer in time. Make sure that it is awake and that Vetro is open there."

struct EndCardRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let end: SessionEnd
    var wake = WakeReach.atTheMac
    var reach = TailnetReach.lanOnly
    var title: String?
    let line: String
    let action: SessionEndAction?

    static let told: [Self] = [
        Self(
            testDescription: "sleep, wake from here",
            end: .macSlept,
            wake: .fromHere,
            title: "X went to sleep.",
            line: "Wake it from here. This works on the network of the Mac.",
            action: .wake
        ),
        Self(
            testDescription: "sleep, another network",
            end: .macSlept,
            wake: .onTheSameNetwork,
            title: "X went to sleep.",
            line: "Join the network of the Mac to wake it from here.",
            action: .connect
        ),
        Self(
            testDescription: "sleep, no wake",
            end: .macSlept,
            title: "X went to sleep.",
            line: "Press a key on the Mac to wake it. "
                + "To keep it awake, turn on Stay Awake for Your Phone in Vetro there.",
            action: .connect
        ),
        Self(
            testDescription: "quit",
            end: .macAppClosed,
            title: "Vetro closed on X.",
            line: "Open Vetro on the Mac to connect again.",
            action: .connect
        ),
        Self(
            testDescription: "sharing is off",
            end: .sharingOff,
            reach: .turnOn,
            title: "Sharing is off on X.",
            line: "Turn it on in Vetro on the Mac.",
            action: .connect
        ),
        Self(
            testDescription: "update",
            end: .macAppUpdates,
            title: "Vetro restarts on X for an update.",
            line: "Connect again in a minute.",
            action: .connect
        ),
        Self(
            testDescription: "update with no return",
            end: .updateNotFinished,
            title: "Vetro on X did not return after the update.",
            line: "Connect again. The Mac can need more time.",
            action: .connect
        ),
        Self(
            testDescription: "refusal",
            end: .accessRefused,
            title: "X refused the connection.",
            line: "Check who can connect in Vetro on the Mac.",
            action: .connect
        ),
        Self(
            testDescription: "unknown device",
            end: .accessRemoved,
            reach: .turnOn,
            line: "The Mac does not know this device. Pair it again.",
            action: .scanCode
        ),
        Self(
            testDescription: "busy",
            end: .macBusy,
            reach: .turnOn,
            line: "Another device controls this Mac. Try again when it is free.",
            action: .connect
        ),
        Self(
            testDescription: "another version",
            end: .unreadableAnswer,
            reach: .signIn,
            line: "The two Vetro apps do not match. Update Vetro on this device and on the Mac.",
            action: .connect
        )
    ]

    static let found: [Self] = [
        Self(
            testDescription: "no answer",
            end: silence,
            line: noAnswerInTime,
            action: .connect
        ),
        Self(
            testDescription: "failed connection",
            end: .networkFailed,
            line: "The connection failed. Check the network, then try again.",
            action: .connect
        ),
        Self(
            testDescription: "saved data",
            end: .deviceDataUnavailable,
            reach: .turnOn,
            line: "This device could not read its saved data. Unlock it, then try again.",
            action: .connect
        ),
        Self(
            testDescription: "no address",
            end: .notConnected(.noAddress),
            reach: .turnOn,
            line: "This Mac has no saved address. Pair it again.",
            action: .scanCode
        ),
        Self(
            testDescription: "Cloudflare sign-in",
            end: .signInNeeded,
            line: "Cloudflare needs a sign-in. Sign in to open this Mac.",
            action: .signInToCloudflare
        ),
        Self(
            testDescription: "Cloudflare refusal",
            end: .deniedByCloudflare,
            line: "Cloudflare does not let you in. Ask the owner of the address for access.",
            action: .signInToCloudflare
        ),
        Self(
            testDescription: "Tailscale rule",
            end: SessionEnd(.peerDeniedByHost(detail: "raw")),
            line: "This Mac allows only its own Tailscale account. "
                + "Sign in to Tailscale with the account of the Mac.",
            action: .tailscale(.useAnotherAccount)
        )
    ]

    static let silentWithTailscale: [Self] = [
        Self(
            testDescription: "Tailscale is off",
            end: silence,
            reach: .turnOn,
            line: "Tailscale is off on this device.",
            action: .tailscale(.turnOn)
        ),
        Self(
            testDescription: "signed out",
            end: .networkFailed,
            reach: .signIn,
            line: "Sign in to Tailscale to reach X from here.",
            action: .tailscale(.signIn)
        ),
        Self(
            testDescription: "expired",
            end: silence,
            reach: .renew,
            line: "Renew sign-in to keep Tailscale. This device keeps its name and its pairings.",
            action: .tailscale(.renew)
        ),
        Self(
            testDescription: "another account",
            end: silence,
            reach: .wrongAccount(otherAccount),
            line: "This device uses a@example.com. X uses b@example.com.",
            action: .tailscale(.useAnotherAccount)
        ),
        Self(
            testDescription: "approval",
            end: silence,
            reach: .awaitingApproval,
            line: "Waiting for approval. "
                + "The owner of your Tailscale network must approve this device.",
            action: .tailscale(.openAdminConsole)
        ),
        Self(
            testDescription: "offline in Tailscale",
            end: silence,
            reach: .offline,
            line: "X is offline in Tailscale. Make sure that it is awake.",
            action: .connect
        ),
        Self(
            testDescription: "Tailscale works",
            end: silence,
            reach: .ready,
            line: noAnswerInTime,
            action: .connect
        ),
        Self(
            testDescription: "Tailscale starts",
            end: silence,
            reach: .contactingTailscale,
            line: noAnswerInTime,
            action: .connect
        )
    ]

    private static let silence = SessionEnd(.unreachable(.timedOut))
    private static let otherAccount = TailnetAccountMismatch(
        nodeLoginName: "a@example.com",
        nodeTailnet: "a.ts.net",
        hostSignerLoginName: "b@example.com",
        hostTailnet: "b.ts.net"
    )
}

@MainActor
@Suite("Each card of a Mac has one button for its step", .serialized, .timeLimit(.minutes(1)))
struct EndCardTests {
    @Test(
        "Each end gives one sentence and the button that does it [control:client-end-one-step]",
        arguments: EndCardRow.told + EndCardRow.found + EndCardRow.silentWithTailscale
    )
    func eachEndHasOneStep(row: EndCardRow) {
        let card = row.end.card(macName: "X", wake: row.wake, reach: row.reach)

        #expect(card.title.map { String(localized: $0) } == row.title)
        #expect(String(localized: card.line) == row.line)
        #expect(card.action == row.action)
    }

    @Test("Only another Mac and an ended Quick Tunnel have no button [control:client-end-no-button]")
    func onlyTwoAnswersHaveNoButton() {
        let answers = RouteDiagnosticStatus.samples(detail: "raw")
        let withNoButton = answers.filter { status in
            SessionEnd(status).card(macName: "X", wake: .fromHere, reach: .lanOnly).action == nil
        }
        #expect(withNoButton == [.authFailed(.hostIdentityMismatch), .unreachable(.quickTunnelExpired)])

        let toldByTailscale = answers.filter { status in
            SessionEnd(status).card(macName: "X", wake: .fromHere, reach: .turnOn).action == .tailscale(.turnOn)
        }
        #expect(toldByTailscale == [
            .unreachable(.tailnetNodeNotRunning),
            .unreachable(.hostResolutionFailed(host: "mac.local")),
            .unreachable(.timedOut),
            .unreachable(.dualWSSProberNotConfigured),
            .unreachable(.connectionFailed(detail: "raw")),
            .unreachable(.transportError(detail: "raw"))
        ])
    }

    @Test("A silent address shows no address and no way through the settings [control:client-end-silent-address]")
    func silentAddressStaysOutOfTheCard() throws {
        let routes: [TransportRoute] = try [
            studioTailnetRoute(),
            .localNetwork(host: "192.168.1.24", port: 47800),
            .cloudflareNamedTunnel(hostname: "mac.example.com")
        ]
        for route in routes {
            let error = ClientPairingError.transportFailed(ConnectionProblem.noAnswer(at: route))
            let failure = try #require(FailedConnection(error))
            #expect(String(localized: failure.text) == noAnswerInTime)
            #expect(failure.reply == .silence)
        }
    }

    @Test("Scan the Code opens the pairing, and no answer from outside asks for it [control:client-end-scan-code]")
    func onlyTheMacAsksForANewCode() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.showSessionEnd(.accessRemoved, of: phone.studio)
        let ended = try #require(store.endedSession)
        let action = try #require(store.endCard(of: ended).action)
        #expect(action == .scanCode)

        await store.run(action, for: ended)
        #expect(store.pairingEntry?.macName == "Studio Mac")

        for error in [
            NetworkAdapterError.unverifiedHandshakeRejection(.unauthorizedPeer),
            .noise(.authenticationFailed),
            .tailscalePeerDenied("raw"),
            .connectionFailed("raw")
        ] {
            #expect(FailedConnection(error)?.action != .scanCode, "\(error)")
        }
    }

    @Test("A silent Mac names the step in Tailscale, but not behind Cloudflare [control:client-end-tailscale-step]")
    func silentMacNamesTheTailscaleStep() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        let local = "lan://192.168.1.24:47800"
        let (throughTailscale, throughCloudflare) = (
            Self.mac("Studio", at: [local, studioTailnetEndpoint]),
            Self.mac("Office", at: [local, studioTailnetEndpoint, "cf://mac.example.com"])
        )
        for mac in [throughTailscale, throughCloudflare] {
            try await phone.save(mac)
        }
        await store.loadPairedHosts()
        store.isRemoteAccessOn = false
        func card(of mac: PairedHostRecord) throws -> EndCard {
            store.showSessionEnd(.networkFailed, of: mac)
            return try store.endCard(of: #require(store.endedSession))
        }
        #expect(try card(of: throughTailscale).action == .connect)

        for mac in [throughTailscale, throughCloudflare] {
            store.firstScreen.missedChecks[mac.publicKeyHex] = .next(after: nil, reason: .noAnswer, at: phone.clock.now)
        }
        let silent = try card(of: throughTailscale)
        #expect(String(localized: silent.line) == "Tailscale is off on this device.")
        #expect(silent.action == .tailscale(.turnOn))
        #expect(store.hasTailscaleStepInEndCard)
        #expect(try card(of: throughCloudflare).action == .connect)
        #expect(!store.hasTailscaleStepInEndCard)

        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)
        #expect(try card(of: throughTailscale).action == .connect)
    }

    @Test("Each card shows one time, in the card of its Mac or above the list [control:card-in-its-mac]")
    func eachCardShowsOnce() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        let macs = [phone.studio, phone.laptop]
        store.productivity.returnMac = phone.laptop
        store.showSessionEnd(.macAppClosed, of: phone.studio)

        #expect(store.noticesInCard(of: phone.studio) == [.ended])
        #expect(store.noticesInCard(of: phone.laptop).isEmpty)
        #expect(store.noticesAboveTheList(of: macs) == [.returnToMac])
        for shown in [[], [phone.laptop]] {
            #expect(store.noticesAboveTheList(of: shown) == [.ended, .returnToMac])
        }

        store.dismissCard()
        store.failoverTargetHost = phone.studio
        store.failoverStatus = .waitingForNetwork(hostName: "Studio Mac")
        #expect(store.noticesAboveTheList(of: macs) == [.reconnection, .returnToMac])
        #expect(store.noticesInCard(of: phone.studio).isEmpty)
        store.cancelFailover()

        store.pendingWakeAttempt = PendingWakeAttempt(
            id: UUID(),
            hostPublicKeyHex: phone.studio.publicKeyHex,
            hostName: phone.studio.hostName
        )
        #expect(store.noticesInCard(of: phone.studio) == [.waking])
        #expect(store.noticesAboveTheList(of: macs) == [.returnToMac])
        store.cancelPendingWake()

        await store.removeHost(phone.studio)
        store.endedSession = EndedSession(
            end: .macAppClosed, macName: "Studio Mac", hostPublicKeyHex: phone.studio.publicKeyHex
        )
        #expect(store.noticesAboveTheList(of: [phone.laptop]).contains(.ended))
    }

    @Test("Beside Cloudflare Sign-In, the card has no second one [control:ipad-card-sign-in]")
    func pageHasOneSignIn() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        let mac = Self.mac("Office", at: ["cf://mac.example.com"])
        try await phone.save(mac)
        await store.loadPairedHosts()
        store.firstScreen.missedChecks[mac.publicKeyHex] = .next(
            after: nil, reason: .needsSignIn, at: phone.clock.now
        )
        store.showSessionEnd(.signInNeeded, of: mac)
        func words(in notices: FirstScreenNotices) async throws -> String {
            try await recognizeRenderedLines(in: VStack { notices }, style: .light).map(\.text).joined(separator: " ")
        }

        let page = try await words(in: FirstScreenNotices(store: store, mac: mac))
        let list = try await words(in: FirstScreenNotices(store: store, macsInList: []))

        #expect(page.contains("Sign in to open this Mac"), "\(page)")
        #expect(!page.contains("Cloudflare Sign-In"), "\(page)")
        #expect(list.contains("Cloudflare Sign-In"), "\(list)")

        try await store.run(.signInToCloudflare, for: #require(store.endedSession))
        #expect(store.openPage == .macDetailsPage(mac, .cloudflareSignIn(hostname: "mac.example.com")))
    }

    @Test("The card of a problem has a button that closes it [control:problem-card-closes]")
    func problemCardCloses() async throws {
        let store = try await SessionPhone.start().store
        store.showProblem("This group has no Mac. Add one in Mac Details.", causedBy: "raw")
        #expect(store.noticesAboveTheList(of: store.pairedHosts) == [.problem])

        store.dismissProblem()

        #expect(store.lastErrorMessage == nil)
        #expect(store.notices(onPageOf: nil).isEmpty)
        #expect(store.supportDetail?.text == "raw")
    }

    private static func mac(_ name: String, at endpoints: [String]) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )
    }
}
