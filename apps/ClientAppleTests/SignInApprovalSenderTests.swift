import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

private let studioKey = String(repeating: "a", count: 64)

struct SheetCase: Sendable {
    let chosenKey: String?
    let asksByItself: Bool
}

@Suite("Sign-in approval sender")
@MainActor
struct SignInApprovalSenderTests {
    private let signInText = "https://login.tailscale.com/a/1a2b3c4d5e"
    private let lanRoute = TransportRoute.localNetwork(host: "192.168.1.42", port: 9443)
    private let connected = ClientConnectionState.connected(
        hostName: "Studio Mac",
        displays: [],
        hostInputEnabled: true
    )

    @Test("Safari only receives a pinned sign-in page [control:client-pinned-sign-in]", arguments: [
        "http://login.tailscale.com/a/test",
        "file:///a/test",
        "https://example.org/a/test",
        "https://login.tailscale.com/admin/machines",
        "https://login.tailscale.com/a/test?source=other"
    ])
    func rejectsUntrustedSignInPage(_ text: String) throws {
        let url = try #require(URL(string: text))
        let prompt: SafariSignInPrompt? = SafariSignInPrompt(url: url)
        #expect(prompt == nil)
    }

    @Test("Safari receives the exact Tailscale login URL")
    func keepsPinnedSignInURL() throws {
        let url = try #require(URL(string: signInText))
        let prompt: SafariSignInPrompt? = SafariSignInPrompt(url: url)
        #expect(prompt?.url == url)
    }

    @Test("On a LAN Session, the button names that Host and sends it the URL [control:approve-bind-client-sender]")
    func lanSessionSendsTheSignInURLToThatHost() async throws {
        let transport = ScriptedDisplayFocusTransport()
        let store = try makeSignInStore(transport: transport)

        let offer = try #require(store.signInApprovalOffer)
        let didSend = await store.sendSignInApproval(offer)

        #expect(offer.hostName == "Studio Mac")
        #expect(didSend)
        #expect(await transport.sentControlMessages == [.clientSignInRequest(url: signInText)])
    }

    @Test(
        "Only the Mac that the person chose gets the sign-in page by itself [control:tailnet-sheet-asks]",
        arguments: [
            SheetCase(chosenKey: studioKey, asksByItself: true),
            SheetCase(chosenKey: String(repeating: "b", count: 64), asksByItself: false),
            SheetCase(chosenKey: nil, asksByItself: false)
        ]
    )
    func onlyTheChosenMacIsAsked(row: SheetCase) async throws {
        let transport = ScriptedDisplayFocusTransport()
        let store = try makeSignInStore(transport: transport)
        let mac = row.chosenKey.map { SessionPhone.mac("Chosen Mac", key: $0) }
        var end: ContinuousClock.Instant?
        let words = try await recognizeRenderedLines(
            in: TailnetSignInSheetView(store: store, mac: mac),
            style: .light
        ) {
            let limit = end ?? .now + .milliseconds(800)
            end = limit
            return limit < .now
        }.map(\.text).joined(separator: " ")

        #expect(await transport.sentControlMessages
            == (row.asksByItself ? [.clientSignInRequest(url: signInText)] : []))
        #expect(words.contains("Now click Open Sign-In Page on Studio Mac") == row.asksByItself, "\(words)")
        #expect(words.contains("Approve on Studio Mac") == !row.asksByItself, "\(words)")
        #expect(words.contains("Sign In Here"), "\(words)")
    }

    @Test("A request for one Mac never goes to the next Mac")
    func requestStaysWithItsMac() async throws {
        let transport = ScriptedDisplayFocusTransport()
        let store = try makeSignInStore(transport: transport)
        let offer = try #require(store.signInApprovalOffer)
        store.activeConnectedHostPublicKeyHex = String(repeating: "b", count: 64)

        #expect(await store.sendSignInApproval(offer) == false)
        #expect(await transport.sentControlMessages.isEmpty)
    }

    @Test("A tap after the Session changes sends nothing")
    func tapAfterTheSessionChangesSendsNothing() async throws {
        let transport = ScriptedDisplayFocusTransport()
        let store = try makeSignInStore(transport: transport)
        let offer = try #require(store.signInApprovalOffer)

        store.activeSessionToken = UUID()
        let didSend = await store.sendSignInApproval(offer)

        #expect(didSend == false)
        #expect(await transport.sentControlMessages.isEmpty)
    }

    @Test("The button shows only during a connected LAN Session with a sign-in URL that the Mac can open")
    func buttonShowsOnlyDuringALANSessionWithAnOpenableURL() throws {
        let signInURL = try #require(URL(string: signInText))
        let localURL = try #require(URL(string: "http://127.0.0.1:8080/a/1a2b3c4d5e"))
        let awaiting = TailnetNodeState.awaitingLogin(signInURL, reason: .notSignedIn)
        let awaitingLocal = TailnetNodeState.awaitingLogin(localURL, reason: .notSignedIn)
        let rows: [OfferRow] = try [
            OfferRow("LAN Session", connected, lanRoute, awaiting, shows: true),
            OfferRow("tailnet Session", connected, studioTailnetRoute(), awaiting, shows: false),
            OfferRow("reconnecting", .reconnecting(hostName: "Studio Mac"), lanRoute, awaiting, shows: false),
            OfferRow("no sign-in URL", connected, lanRoute, .awaitingApproval, shows: false),
            OfferRow("URL that fails the check", connected, lanRoute, awaitingLocal, shows: false)
        ]

        for row in rows {
            let offer = SignInApprovalOffer.current(
                connection: row.connection,
                hostPublicKeyHex: studioKey,
                route: row.route,
                sessionToken: UUID(),
                node: row.node
            )
            #expect((offer != nil) == row.shows, "\(row.name)")
        }
    }

    @Test("The Tailscale page offers sign-in in a LAN Session, and its sheet offers approval on that Host")
    func pageOffersSignInAndThenApprovalOnThatHost() throws {
        let store = try makeSignInStore(transport: ScriptedDisplayFocusTransport())
        let signInURL = try #require(URL(string: signInText))
        store.tailnetNodeState = .stopped
        #expect(store.tailnetPageStatus().action == .signIn)

        store.tailnetNodeState = .awaitingLogin(signInURL, reason: .notSignedIn)

        #expect(store.tailnetPageStatus().action == .continueSignIn(signInURL))
        #expect(store.signInApprovalOffer?.hostName == "Studio Mac")
    }

    @Test(
        "The Tailscale page offers Renew in a LAN Session with an expired key, and nothing for a running node",
        arguments: try [
            (TailnetNodeState.signedOut(.keyExpired), TailnetJoinAction.renew),
            (.running(#require(signedInClientStatus().selfNode)), nil)
        ] as [(TailnetNodeState, TailnetJoinAction?)]
    )
    func pageFollowsTheNodeInALANSession(node: TailnetNodeState, action: TailnetJoinAction?) throws {
        let store = try makeSignInStore(transport: ScriptedDisplayFocusTransport())

        store.tailnetNodeState = node

        #expect(store.tailnetPageStatus().action == action)
    }

    @Test("Keyboard capture pauses through a reconnect while the root sign-in sheet is open and runs after it closes")
    func keyboardCaptureWaitsForTheRootSignInSheetThroughAReconnect() async throws {
        let store = try makeSignInStore(transport: ScriptedDisplayFocusTransport())
        await store.setWorkspaceFocused(true)
        store.tailnetSignInSheet = .signIn(mac: nil)
        await store.setModalPresented(true)
        let isPausedWithSheet = store.keyboardForwarder.isForwardingPaused

        await store.disconnect(reason: "user disconnected")
        store.connectionState = connected
        await store.setWorkspaceFocused(true)
        let sheetAfterReconnect = store.tailnetSignInSheet
        let isPausedAfterReconnect = store.keyboardForwarder.isForwardingPaused
        store.tailnetSignInSheet = nil
        await store.setModalPresented(false)

        #expect(isPausedWithSheet)
        #expect(sheetAfterReconnect == .signIn(mac: nil))
        #expect(isPausedAfterReconnect)
        #expect(store.keyboardForwarder.isForwardingPaused == false)
    }

    private func makeSignInStore(transport: ScriptedDisplayFocusTransport) throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let store = try WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            tailnetSettings: makeIsolatedTailnetSettings(),
            networkPathMonitor: nil
        )
        store.activeTransport = transport
        store.connectionState = connected
        store.activeTransportRoute = lanRoute
        store.activeConnectedHostPublicKeyHex = studioKey
        store.tailnetNodeState = try .awaitingLogin(#require(URL(string: signInText)), reason: .notSignedIn)
        return store
    }
}

private struct OfferRow {
    let name: String
    let connection: ClientConnectionState
    let route: TransportRoute
    let node: TailnetNodeState
    let shows: Bool

    init(
        _ name: String,
        _ connection: ClientConnectionState,
        _ route: TransportRoute,
        _ node: TailnetNodeState,
        shows: Bool
    ) {
        self.name = name
        self.connection = connection
        self.route = route
        self.node = node
        self.shows = shows
    }
}
