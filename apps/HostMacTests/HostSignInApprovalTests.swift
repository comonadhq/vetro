import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Host sign-in approval")
@MainActor
struct HostSignInApprovalTests {
    private let signInURL = "https://login.tailscale.com/a/1a2b3c4d5e"
    private let newerSignInURL = "https://login.tailscale.com/a/9f8e7d6c5b"

    @Test("The floating sign-in approval panel names Vetro for Mac")
    func signInApprovalPanelNamesTheApp() throws {
        let prompt = SignInApprovalPrompt(
            id: UUID(),
            sessionID: UUID(),
            clientName: "Field Tablet",
            hostName: "Studio Mac",
            urlText: signInURL
        )

        let text = try visibleText(
            of: SignInApprovalPromptView(prompt: prompt, onOpen: {}, onDismiss: {}),
            expecting: ["Vetro for Mac"]
        )

        #expect(text.contains("Vetro for Mac"))
        #expect(text.lacks("Vetro Host"))
    }

    @Test("One click on a valid LAN request opens it once, and 0 clicks open 0 pages")
    func oneClickOnAValidLANRequestOpensItOnce() async throws {
        let fixture = try await SignInApprovalFixture.start()
        defer { Task { await fixture.controller.stopHosting() } }
        let session = try await fixture.connect(.localNetwork)

        await fixture.request(signInURL, on: session)
        let prompt = try #require(fixture.controller.signInApproval.prompt)
        let opensBeforeClick = fixture.opened.urls
        fixture.controller.openSignInApproval(promptID: prompt.id)
        fixture.controller.openSignInApproval(promptID: prompt.id)

        #expect(prompt.clientName == "iPhone 17 Pro")
        #expect(prompt.hostName == "Studio Mac")
        #expect(opensBeforeClick.isEmpty)
        #expect(fixture.opened.urls == [signInURL])
        #expect(fixture.controller.signInApproval.prompt == nil)
    }

    @Test("A tailnet request and a URL that fails the check show no prompt and open 0 pages")
    func tailnetRequestAndFailingURLOpenNothing() async throws {
        let fixture = try await SignInApprovalFixture.start()
        defer { Task { await fixture.controller.stopHosting() } }
        let rows: [(PeerTransportKind, String)] = [
            (.tailscaleDirect, signInURL),
            (.localNetwork, "https://login.tailscale.com/admin/settings/keys")
        ]

        for (transport, url) in rows {
            let session = try await fixture.connect(transport)
            await fixture.request(url, on: session)

            #expect(fixture.controller.signInApproval.prompt == nil, "\(transport) \(url)")
        }
        #expect(fixture.opened.urls.isEmpty)
    }

    @Test("A second request closes the old prompt, so a click opens only its own [control:approve-bind-host-click]")
    func secondRequestClosesTheOldPromptAndAClickOpensOnlyItsOwnRequest() async throws {
        let fixture = try await SignInApprovalFixture.start()
        defer { Task { await fixture.controller.stopHosting() } }
        let session = try await fixture.connect(.localNetwork)

        await fixture.request(signInURL, on: session)
        let first = try #require(fixture.controller.signInApproval.prompt)
        await fixture.request(newerSignInURL, on: session)
        let second = try #require(fixture.controller.signInApproval.prompt)
        fixture.controller.openSignInApproval(promptID: first.id)
        let opensAfterOldClick = fixture.opened.urls
        fixture.controller.openSignInApproval(promptID: second.id)

        #expect(second.urlText == newerSignInURL)
        #expect(opensAfterOldClick.isEmpty)
        #expect(fixture.opened.urls == [newerSignInURL])
    }

    @Test("A Session end or a new Session clears the prompt, and its click opens 0 pages")
    func sessionEndClearsThePrompt() async throws {
        let fixture = try await SignInApprovalFixture.start()
        defer { Task { await fixture.controller.stopHosting() } }
        let replaced = try await fixture.connect(.localNetwork)
        await fixture.request(signInURL, on: replaced)
        let replacedPrompt = try #require(fixture.controller.signInApproval.prompt)

        let ended = try await fixture.connect(.localNetwork)
        let afterReplacement = fixture.controller.signInApproval.prompt
        await fixture.request(newerSignInURL, on: ended)
        let endedPrompt = try #require(fixture.controller.signInApproval.prompt)
        await fixture.controller.handleSessionEvent(
            .disconnected(sessionID: ended.sessionID, peerPublicKey: ended.peerPublicKey, wasPreempted: false)
        )
        let afterEnd = fixture.controller.signInApproval.prompt
        fixture.controller.openSignInApproval(promptID: replacedPrompt.id)
        fixture.controller.openSignInApproval(promptID: endedPrompt.id)

        #expect(afterReplacement == nil)
        #expect(afterEnd == nil)
        #expect(fixture.opened.urls.isEmpty)
    }

    @Test("A prompt clears at 10 minutes on the clock, and its click opens 0 pages", .timeLimit(.minutes(1)))
    func promptClearsAtTenMinutes() async throws {
        let fixture = try await SignInApprovalFixture.start()
        defer { Task { await fixture.controller.stopHosting() } }
        let session = try await fixture.connect(.localNetwork)

        await fixture.request(signInURL, on: session)
        let prompt = try #require(fixture.controller.signInApproval.prompt)
        await fixture.clock.waitForSleeps(1)
        try #require(fixture.clock.pendingDeadlines == [.seconds(600)])
        fixture.clock.advance(by: .seconds(600))
        await fixture.controller.signInApprovalExpiry?.value
        let afterTenMinutes = fixture.controller.signInApproval.prompt
        fixture.controller.openSignInApproval(promptID: prompt.id)

        #expect(afterTenMinutes == nil)
        #expect(fixture.opened.urls.isEmpty)
    }

    @Test("The prompt names the Client by its stored Pairing on one line, not by the name that the Client sends")
    func promptNamesTheStoredPairingOnOneLine() async throws {
        let fixture = try await SignInApprovalFixture.start(pairingName: "iPhone 17\nPro")
        defer { Task { await fixture.controller.stopHosting() } }
        let session = try await fixture.connect(.localNetwork)
        fixture.controller.activePeerName = "Studio Mac Security"

        await fixture.request(signInURL, on: session)

        #expect(fixture.controller.signInApproval.prompt?.clientName == "iPhone 17 Pro")
    }
}

@MainActor
private final class OpenedURLs {
    var urls: [String] = []
}

@MainActor
private struct SignInApprovalFixture {
    let controller: HostSessionController
    let opened: OpenedURLs
    let clock: HostManualClock
    let pairing: PairedPeer

    static func start(pairingName: String = "iPhone 17 Pro") async throws -> Self {
        let opened = OpenedURLs()
        let clock = HostManualClock()
        let pairing = makePairedPeer(name: pairingName, tailnetNodeID: nil)
        let controller = try makeRemoteSetupHost(
            hostTailnet: nil,
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            peerStore: InMemoryPeerStore(initialPeers: [pairing]),
            remoteSetupClock: clock,
            openURL: { opened.urls.append($0.absoluteString) }
        )
        try await controller.startHosting(port: 0)
        return Self(controller: controller, opened: opened, clock: clock, pairing: pairing)
    }

    func connect(_ transport: PeerTransportKind) async throws -> AuthenticatedPeerSession {
        let session = try AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: "iPhone 17 Pro",
            peerPublicKey: pairing.noisePublicKey(),
            shortAuthenticationString: "123-456",
            wasNewlyPaired: false,
            sessionState: SessionStateMachine(),
            transportKind: transport
        )
        await controller.handleSessionEvent(.connected(session))
        return session
    }

    func request(_ url: String, on session: AuthenticatedPeerSession) async {
        guard let arbiter = controller.sessionArbiter else {
            Issue.record("The Host has no session arbiter")
            return
        }
        await controller.handleControlMessage(
            .clientSignInRequest(url: url),
            sessionID: session.sessionID,
            on: arbiter
        )
    }
}
