import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

private let unreached = "This device did not reach the Mac. Join the Wi-Fi network of the Mac, then try again."

private let internalNames = [
    "noise", "base64url", "x25519", "lan", "quic", "handshake", "keychain", "host", "tailnet"
]

@Suite("A new person pairs with one scan")
@MainActor
struct FirstRunPairingTests {
    @Test("Each pairing failure has a plain sentence with a next step [control:client-setup-plain-words]", arguments: [
        (NetworkAdapterError.connectionFailed("NWError 61"), unreached),
        (.requestTimedOut, unreached),
        (.unverifiedHandshakeRejection(.tailscalePeerDenied), unreached),
        (.pairingTokenExpired, "This code is too old. Scan the new code on your Mac."),
        (.unverifiedHandshakeRejection(.pairingReplayed), "This code is too old. Scan the new code on your Mac."),
        (.manualVerificationDenied, "The Mac did not accept the pairing. Scan the new code on your Mac."),
        (.noise(.authenticationFailed), "The Mac did not accept the pairing. Scan the new code on your Mac."),
        (
            .protocolViolation(.unsupportedProtocolVersion(12)),
            "The two Vetro apps do not match. Update Vetro on this device and on the Mac."
        ),
        (
            .unverifiedHandshakeRejection(.hostBusy),
            "Another device controls this Mac. End that Session, then pair again."
        ),
        (.peerPersistenceFailed("disk"), "The Mac could not save the pairing. Open Vetro for Mac, then pair again.")
    ])
    func failuresUsePlainWords(error: NetworkAdapterError, sentence: String) throws {
        #expect(ClientPairingError.failure(for: error).userMessage.key == sentence)
        try Self.expectPlainWords(in: sentence)
    }

    @Test("A failure of typed details names no scan [control:client-typed-words]", arguments: [
        (NetworkAdapterError.pairingTokenExpired, "This key is too old. Copy the new One-Time Key from your Mac."),
        (
            .manualVerificationDenied,
            "The Mac did not accept these details. Copy the new details from your Mac."
        ),
        (.hostBusy, "Another device controls this Mac. End that Session, then pair again.")
    ])
    func typedDetailsNameNoScan(failure: NetworkAdapterError, sentence: String) async throws {
        let store = Self.makeStore(transport: CodeWatchingTransport(failure: failure))
        let attempt = PairingAttempt()
        attempt.start(.manual(Self.typedDetails()), in: store) { _ in }
        try await waitForClientCondition { !attempt.isRunning }
        #expect(attempt.errorMessage?.key == sentence)
        #expect(store.lastErrorMessage?.key == sentence)
        try Self.expectPlainWords(in: sentence)
    }

    @Test("The other setup texts are plain in each language [control:client-setup-plain-texts]")
    func setupTextsUsePlainWords() throws {
        for error in [
            ClientPairingError.cameraFailed, .localNetworkOff, .invalidQRCode("no endpoints in payload"),
            .expiredPayload,
            .persistenceFailed("errSecInteractionNotAllowed"), .tailnetPeerDenied, .busyWithAnotherConnection
        ] {
            #expect(!String(localized: error.userMessage).contains("errSec"))
            #expect(!String(localized: error.userMessage).contains("endpoints"))
            try Self.expectPlainWords(in: error.userMessage.key)
        }
    }

    @Test(
        "Each language names a control of the Mac app as the Mac shows it [control:client-mac-button-name]",
        arguments: [
            ("Pair Device", 6), ("Unlock With iPhone", 5), ("Mac Key", 2), ("One-Time Key", 4), (
                "Copy Pairing Link",
                2
            ),
            ("Open Sign-In Page", 2)
        ]
    )
    func eachLanguageNamesTheControlOfTheMac(name: String, count: Int) throws {
        let entries = try Self.loadTexts().strings.filter {
            $0.key.range(of: "\(name)\\b", options: .regularExpression) != nil
        }
        #expect(entries.count == count)
        for (key, entry) in entries {
            for language in StringCatalogTests.expectedLanguages {
                let text = try #require(entry.localizations?[language]?.stringUnit?.value, "\(language) \(key)")
                #expect(text.contains(name), "\(language): \(text)")
            }
        }
    }

    @Test("The phone shows a code only on a route that asks [control:client-code-only-when-asked]", arguments: [
        (["lan://127.0.0.1:50000"], nil, [false]),
        (["lan://127.0.0.1:50000", "cfq://one-two.trycloudflare.com"], nil, [false]),
        (
            ["lan://127.0.0.1:50000", "cfq://one-two.trycloudflare.com"],
            NetworkAdapterError.connectionFailed("NWError 61"),
            [false, true]
        )
    ])
    func codeShowsOnlyWhenTheMacAsks(endpoints: [String], lan: NetworkAdapterError?, showsCode: [Bool]) async throws {
        let transport = CodeWatchingTransport(failure: lan)
        let store = Self.makeStore(transport: transport)
        _ = try await store.pairWithQRURI(Self.code(endpoints: endpoints).encodeURI())
        #expect(await transport.gaveCode == showsCode)
    }

    @Test("Manual details always show the code")
    func manualDetailsShowTheCode() async throws {
        let transport = CodeWatchingTransport()
        let store = Self.makeStore(transport: transport)
        _ = try await store.pairWithManualInput(Self.typedDetails())
        #expect(await transport.gaveCode == [true])
    }

    @Test("A scan ends with one paired Mac, also for a Mac with a Tailscale route [control:client-pair-opens-session]")
    func scanEndsWithOneMac() async throws {
        for endpoints in [["lan://127.0.0.1:50000"], ["lan://127.0.0.1:50000", studioTailnetEndpoint]] {
            let store = Self.makeStore(transport: CodeWatchingTransport())
            let attempt = PairingAttempt()
            var paired: [PairedHostRecord] = []
            try attempt.start(.qrURI(Self.code(endpoints: endpoints).encodeURI()), in: store) { paired.append($0) }
            try await waitForClientCondition { !attempt.isRunning }
            #expect(store.pairedHosts.count == 1)
            #expect(paired == store.pairedHosts)
        }
    }

    @Test("The screen stays on only while a pairing runs [control:client-pair-screen-on]", arguments: [
        nil, NetworkAdapterError.requestTimedOut
    ])
    func screenStaysOnWhileAPairingRuns(failure: NetworkAdapterError?) async throws {
        let transport = CodeWatchingTransport(failure: failure, isHeld: true)
        let store = Self.makeStore(transport: transport)
        var staysOn: [Bool] = []
        store.setScreenStaysOn = { staysOn.append($0) }
        let attempt = PairingAttempt()
        try attempt.start(.qrURI(Self.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI()), in: store) { _ in }

        try await waitForClientCondition { await transport.gaveCode.count == 1 }
        #expect(staysOn == [true])

        await transport.release()
        try await waitForClientCondition { !attempt.isRunning }
        #expect(staysOn == [true, false])
    }

    @Test("A sheet that closes during the pairing opens no Session later [control:client-pair-close-no-session]")
    func closedSheetOpensNoSession() async throws {
        for failure in [nil, NetworkAdapterError.connectionClosed] {
            let transport = CodeWatchingTransport(failure: failure, isHeld: true)
            let store = Self.makeStore(transport: transport)
            let attempt = PairingAttempt()
            var paired: [PairedHostRecord] = []
            let code = try Self.code(endpoints: ["lan://127.0.0.1:50000", studioTailnetEndpoint])
            attempt.start(.qrURI(code.encodeURI()), in: store) { paired.append($0) }
            try await waitForClientCondition { await transport.gaveCode.count == 1 }
            attempt.cancel()
            await transport.release()
            try await waitForClientCondition { !attempt.isRunning }
            #expect(paired.isEmpty)
            #expect(attempt.errorMessage == nil)
            #expect(store.pendingTailnetPairing == nil)
        }
    }

    @Test("A failure stops the camera, and one tap starts it again [control:client-pair-scan-again]")
    func failureStopsTheCamera() async throws {
        let transport = CodeWatchingTransport(failure: .hostBusy)
        let store = Self.makeStore(transport: transport)
        let attempt = PairingAttempt()
        let code = try Self.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI()
        for _ in 1 ... 3 {
            attempt.scanned(code, in: store) { _ in }
            try await waitForClientCondition { !attempt.isRunning }
        }
        #expect(await transport.gaveCode.count == 1)
        #expect(attempt.errorMessage?.key == "Another device controls this Mac. End that Session, then pair again.")
        #expect(attempt.scan == .waitingForTap)

        attempt.lookAgain(in: store)
        #expect(attempt.errorMessage == nil)
        attempt.scanned(code, in: store) { _ in }
        try await waitForClientCondition { !attempt.isRunning }
        #expect(await transport.gaveCode.count == 2)
    }

    @Test("The camera goes on after a wrong code and ignores that code [control:client-pair-dead-code]")
    func cameraGoesOnAfterAWrongCode() async throws {
        let store = Self.makeStore(transport: CodeWatchingTransport())
        let attempt = PairingAttempt()
        attempt.scanned("https://example.com", in: store) { _ in }
        try await waitForClientCondition { !attempt.isRunning }
        #expect(attempt.errorMessage == ClientPairingError.invalidQRCode("").userMessage)

        attempt.scanned("https://vetro.comonad.co.uk", in: store) { _ in }
        try await waitForClientCondition { !attempt.isRunning }
        #expect(attempt.errorMessage?.key == "This code opens the page of Vetro. On your Mac, click Back to the Code.")
        #expect(attempt.scan == .looking)

        attempt.scanned("https://example.com", in: store) { _ in }
        #expect(!attempt.isRunning)
        try attempt.scanned(Self.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI(), in: store) { _ in }
        try await waitForClientCondition { !attempt.isRunning }
        #expect(attempt.errorMessage == nil)
        #expect(store.pairedHosts.count == 1)
    }

    @Test("The first page names the address for the Mac and has a button to send it [control:client-mac-address]")
    func firstPageNamesTheAddressForTheMac() async throws {
        let lines = try await recognizeRenderedLines(in: MacSetupCard(), style: .light).map(\.text)

        #expect(lines.contains { $0.wholeMatch(of: /vetro\.comonad\.co\.uk.mac/) != nil }, "\(lines)")
        #expect(lines.contains { $0.contains("Send to Mac") }, "\(lines)")
    }

    @Test("The steps for the first Mac fit an iPhone at each text size", arguments: DynamicTypeSize.allCases)
    func stepsForTheFirstMacFitTheScreen(_ size: DynamicTypeSize) {
        let steps = UIHostingController(rootView: MacSetupCard().dynamicTypeSize(size))
        #expect(steps.sizeThatFits(in: CGSize(width: 361, height: 4000)).width <= 361)
    }

    @Test("A found Mac shows until it is paired [control:client-nearby-macs]")
    func foundMacShowsUntilItIsPaired() async throws {
        let store = Self.makeStore(transport: CodeWatchingTransport())
        let (own, other) = (NoisePrivateKey().publicKey, NoisePrivateKey().publicKey)
        store.setDiscoveredHostsForTesting([own, other].map(Self.found))
        #expect(store.newNearbyMacs.count == 2)

        let code = try Self.code(endpoints: ["lan://127.0.0.1:50000"], key: own)
        _ = try await store.pairWithQRURI(code.encodeURI())
        #expect(store.newNearbyMacs == [Self.found(other)])
    }

    @Test("A code from the Camera app opens the scanner and pairs nothing [control:client-pair-address]")
    func cameraAppCodeOpensTheScanner() async throws {
        let transport = CodeWatchingTransport()
        let store = Self.makeStore(transport: transport)
        let address = try #require(URL(string: Self.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI()))
        await store.handleOpenedURL(address)
        let entry = try #require(store.pairingEntry)
        #expect(await transport.gaveCode.isEmpty)
        #expect(store.pairedHosts.isEmpty)
        await store.handleOpenedURL(address)
        #expect(store.pairingEntry == entry)

        store.pairingEntry = nil
        store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true)
        await store.handleOpenedURL(address)
        #expect(store.pairingEntry == nil)
    }

    @Test("A code from the Camera app replaces another open sheet [control:client-pair-address-sheet]")
    func cameraAppCodeReplacesAnotherSheet() async throws {
        let store = Self.makeStore(transport: CodeWatchingTransport())
        let address = try #require(URL(string: Self.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI()))
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = root
            window.makeKeyAndVisible()
            store.isPlanPagePresented = true
            try await waitForClientCondition(label: "the first sheet") { root.presentedViewController != nil }
            let first = root.presentedViewController

            await store.handleOpenedURL(address)
            try await waitForClientCondition(timeout: .seconds(8), label: "the scanner") {
                root.presentedViewController != nil && root.presentedViewController !== first
            }
            #expect(!store.isPlanPagePresented)
            #expect(store.pairingEntry != nil)
        }
    }

    private static func found(_ key: NoisePublicKey) -> DiscoveredLocalHost {
        DiscoveredLocalHost(
            serviceName: "Studio Mac",
            domain: "local.",
            hostPublicKeyFingerprint: String(key.hexString.prefix(16)),
            port: 47800,
            endpoint: .hostPort(host: "127.0.0.1", port: 47800)
        )
    }

    private static func typedDetails() -> ManualPairingInput {
        ManualPairingInput(
            hostAddress: "127.0.0.1",
            portString: "50000",
            hostPublicKeyBase64URL: NoisePrivateKey().publicKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString
        )
    }

    static func code(endpoints: [String], key: NoisePublicKey = NoisePrivateKey().publicKey) throws -> PairingPayload {
        try PairingPayload(
            hostPublicKey: key,
            preSharedKey: .generate(),
            expiresAtUnixSeconds: 2_000_000_000,
            endpoints: endpoints,
            hostName: "Studio Mac"
        )
    }

    static func makeStore(
        transport: CodeWatchingTransport,
        lock: FaceIDLockController? = nil
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: lock,
            enableBonjour: false,
            clock: { 1_900_000_000 },
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
    }

    private static func loadTexts() throws -> StringCatalogFile {
        try StringCatalogFile.load(
            from: URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("ClientApple/Localizable.xcstrings")
        )
    }

    private static func expectPlainWords(in key: String) throws {
        let catalog = try loadTexts()
        let entry = try #require(catalog.strings[key], "\(key)")
        for language in StringCatalogTests.expectedLanguages {
            let text = try #require(entry.localizations?[language]?.stringUnit?.value, "\(language) \(key)")
            let words = Set(text.split { !$0.isLetter && !$0.isNumber }.map { $0.lowercased() })
            #expect(words.isDisjoint(with: internalNames), "\(language): \(text)")
        }
    }
}

actor CodeWatchingTransport: ClientTransportSession {
    private(set) var gaveCode: [Bool] = []
    private(set) var connectCount = 0
    private let failure: NetworkAdapterError?
    private var isHeld: Bool
    private var held: CheckedContinuation<Void, Never>?

    init(failure: NetworkAdapterError? = nil, isHeld: Bool = false) {
        self.failure = failure
        self.isHeld = isHeld
    }

    func release() {
        isHeld = false
        held?.resume()
        held = nil
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        gaveCode.append(onProvisionalSAS != nil)
        if isHeld {
            await withCheckedContinuation { held = $0 }
        }
        if let failure {
            throw failure
        }
        return "482913"
    }

    func pair(
        dualWSSEndpoint _: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey,
        preSharedKey _: NoisePreSharedKey,
        clientName _: String,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        gaveCode.append(onProvisionalSAS != nil)
        return "482913"
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        "482913"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        connectCount += 1
        return "482913"
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {}

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        throw .connectionClosed
    }

    func close() async {}
}

extension FirstRunPairingTests {
    @Test("The Mac app has one name for the unlock from the iPhone [control:mac-unlock-one-name]")
    func macHasOneNameForTheUnlock() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "HostMac")
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        let texts = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        #expect(texts.contains("title: \"Unlock With iPhone\""))
        #expect(!texts.contains("Remote unlock"))
        #expect(!texts.contains("Remote Lock Screen"))
    }
}
