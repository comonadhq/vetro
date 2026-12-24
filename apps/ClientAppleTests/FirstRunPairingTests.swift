import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

private let unreached = """
This device did not reach the Mac. Use the same Wi-Fi network, and allow Local Network for Vetro in Settings.
"""

@Suite("A new person pairs with one scan")
@MainActor
struct FirstRunPairingTests {
    @Test("Each pairing failure has a plain sentence with a next step [control:client-setup-plain-words]", arguments: [
        (NetworkAdapterError.connectionFailed("NWError 61"), unreached),
        (.requestTimedOut, unreached),
        (.pairingTokenExpired, "This code is too old. Scan the new code on your Mac."),
        (.unverifiedHandshakeRejection(.pairingReplayed), "This code is too old. Scan the new code on your Mac."),
        (.manualVerificationDenied, "The Mac did not accept the pairing. Scan the new code on your Mac."),
        (
            .unverifiedHandshakeRejection(.hostBusy),
            "Another device controls this Mac. End that Session, then scan again."
        ),
        (.peerPersistenceFailed("disk"), "The Mac could not save the pairing. Open Vetro for Mac, then scan again.")
    ])
    func failuresUsePlainWords(error: NetworkAdapterError, sentence: String) throws {
        #expect(ClientPairingError.transportFailed(ClientPairingError.sentence(for: error)).userMessage.key == sentence)
        try Self.expectPlainWords(in: sentence)
    }

    @Test("The other setup texts are plain in each language [control:client-setup-plain-texts]")
    func setupTextsUsePlainWords() throws {
        for error in [
            ClientPairingError.cameraPermissionDenied, .invalidQRCode("no endpoints in payload"), .expiredPayload,
            .persistenceFailed("errSecInteractionNotAllowed"), .tailnetPeerDenied
        ] {
            #expect(!String(localized: error.userMessage).contains("errSec"))
            #expect(!String(localized: error.userMessage).contains("endpoints"))
            try Self.expectPlainWords(in: error.userMessage.key)
        }
    }

    @Test("The phone shows a code only when the Mac asks for it [control:client-code-only-when-asked]", arguments: [
        (["lan://127.0.0.1:50000"], false),
        (["lan://127.0.0.1:50000", "cfq://one-two.trycloudflare.com"], true)
    ])
    func codeShowsOnlyWhenTheMacAsks(endpoints: [String], showsCode: Bool) async throws {
        let transport = CodeWatchingTransport()
        let store = Self.makeStore(transport: transport)
        _ = try await store.pairWithQRURI(Self.code(endpoints: endpoints).encodeURI())
        #expect(await transport.gaveCode == [showsCode])
    }

    @Test("Manual details always show the code")
    func manualDetailsShowTheCode() async throws {
        let transport = CodeWatchingTransport()
        let store = Self.makeStore(transport: transport)
        _ = try await store.pairWithManualInput(ManualPairingInput(
            hostAddress: "127.0.0.1",
            portString: "50000",
            hostPublicKeyBase64URL: NoisePrivateKey().publicKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString
        ))
        #expect(await transport.gaveCode == [true])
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

    static func makeStore(transport: CodeWatchingTransport) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            clock: { 1_900_000_000 },
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
    }

    private static func expectPlainWords(in key: String) throws {
        let catalog = try StringCatalogFile.load(
            from: URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("ClientApple/Localizable.xcstrings")
        )
        let entry = try #require(catalog.strings[key], "\(key)")
        for language in StringCatalogTests.expectedLanguages {
            let text = try #require(entry.localizations?[language]?.stringUnit?.value, "\(language) \(key)")
            let words = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))
            let internalNames = ["Noise", "base64url", "X25519", "LAN", "QUIC", "handshake", "Keychain", "Host"]
            #expect(words.isDisjoint(with: internalNames), "\(language): \(text)")
        }
    }
}

actor CodeWatchingTransport: ClientTransportSession {
    private(set) var gaveCode: [Bool] = []
    private let failure: NetworkAdapterError?

    init(failure: NetworkAdapterError? = nil) {
        self.failure = failure
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        gaveCode.append(onProvisionalSAS != nil)
        if let failure {
            throw failure
        }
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
        "482913"
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {}

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        throw .connectionClosed
    }

    func close() async {}
}
