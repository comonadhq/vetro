import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
import UIKit
@testable import VetroClient

final class NearbyScript: Sendable {
    private let searches = Mutex<[AsyncStream<NearbyMacEvent>.Continuation]>([])

    var count: Int {
        searches.withLock { $0.count }
    }

    var hasSearched: Bool {
        searches.withLock { !$0.isEmpty }
    }

    var events: NearbyMacEvents {
        { [self] in
            let (stream, continuation) = AsyncStream.makeStream(of: NearbyMacEvent.self)
            searches.withLock { $0.append(continuation) }
            return stream
        }
    }

    func send(_ event: NearbyMacEvent) {
        _ = searches.withLock { $0.last?.yield(event) }
    }
}

@MainActor
@Suite("Vetro asks for the local network after a tap", .serialized)
struct LocalNetworkTests {
    @Test("With no Mac, the search waits for the first tap of the person [control:client-network-after-tap]")
    func searchWaitsForTheFirstTap() async throws {
        let defaults = try #require(UserDefaults(suiteName: "vetro.network.\(UUID().uuidString)"))
        let script = NearbyScript()
        let store = Self.makeStore(script, defaults: defaults)
        await store.startDiscoveryAndLoad()
        #expect(!script.hasSearched)
        #expect(store.nearby.access == .unknown)

        store.askForLocalNetwork()
        store.askForLocalNetwork()
        try await waitForClientCondition(label: "the search") { script.count == 1 }
        #expect(store.nearby.access == .asking)
        let mac = Self.found("Studio Mac")
        script.send(.macs([mac]))
        try await waitForClientCondition(label: "the answer") { store.nearby.access == .allowed }
        #expect(store.newNearbyMacs == [mac])

        let nextScript = NearbyScript()
        let next = Self.makeStore(nextScript, defaults: defaults)
        await next.startDiscoveryAndLoad()
        try await waitForClientCondition(label: "the next start") { nextScript.count == 1 }
        #expect(next.nearby.access == .unknown)
    }

    @Test("With a paired Mac, the search starts with the app")
    func searchStartsWithAPairedMac() async throws {
        let script = NearbyScript()
        let phone = try await SessionPhone.start()
        phone.store.nearby.events = script.events
        await phone.store.startDiscoveryAndLoad()
        try await phone.wait("the search") { script.count == 1 }
    }

    @Test(
        "An open question is no refusal, and a refusal offers the setting [control:client-network-refused]"
    )
    func openQuestionIsNoRefusal() async throws {
        let script = NearbyScript()
        let store = Self.makeStore(script)
        store.askForLocalNetwork()
        try await waitForClientCondition(label: "the search") { script.count == 1 }

        store.isSceneActive = false
        script.send(.access(isAllowed: false))
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.nearby.access == .asking)
        #expect(store.notices(onPageOf: nil).isEmpty)

        store.isSceneActive = true
        try await waitForClientCondition(label: "the refusal") { store.nearby.access == .refused }
        #expect(store.notices(onPageOf: nil) == [.localNetworkOff])
        let page = FirstMacPage(store: store, isWide: false) { _ in }
        let words = try await recognizeRenderedLines(in: page, style: .light).map(\.text).joined(separator: " ")
        #expect(words.contains("Vetro may not use your network"), "\(words)")
        #expect(words.contains("Open Settings"), "\(words)")

        store.searchAgainAfterRefusal()
        try await waitForClientCondition(label: "the next search") { script.count == 2 }
        #expect(store.nearby.access == .refused)
        script.send(.access(isAllowed: true))
        try await waitForClientCondition(label: "the permission") { store.nearby.access == .allowed }
        #expect(store.notices(onPageOf: nil).isEmpty)
    }

    @Test("A search with no answer ends the line about the question")
    func silentSearchEndsTheLine() async throws {
        let store = Self.makeStore(NearbyScript())
        store.askForLocalNetwork()
        try await waitForClientCondition(label: "the end of the line") { store.nearby.access == .unknown }
    }

    @Test(
        "A code waits for the answer and runs again after the change in Settings [control:client-network-pairing]"
    )
    func codeWaitsForTheAnswer() async throws {
        let transport = CodeWatchingTransport()
        let script = NearbyScript()
        let store = Self.makeStore(script, transport: transport)
        store.nearby.beat = .milliseconds(200)
        store.askForLocalNetwork()
        try await waitForClientCondition(label: "the search") { script.count == 1 }
        let attempt = PairingAttempt()
        var paired: [PairedHostRecord] = []
        let code = try FirstRunPairingTests.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI()

        attempt.scanned(code, in: store) { paired.append($0) }
        try await Task.sleep(for: .milliseconds(150))
        #expect(await transport.gaveCode.isEmpty)
        #expect(attempt.foundMac == "Studio Mac")

        script.send(.access(isAllowed: false))
        try await waitForClientCondition(label: "the refusal") { attempt.notice == .localNetworkOff }
        #expect(await transport.gaveCode.isEmpty)
        #expect(store.lastErrorMessage == nil)
        #expect(attempt.foundMac == nil)

        store.searchAgainAfterRefusal()
        try await waitForClientCondition(label: "the next search") { script.count == 2 }
        script.send(.access(isAllowed: true))
        try await waitForClientCondition(label: "the permission") { store.nearby.access == .allowed }
        attempt.tryAgainWithLocalNetwork(in: store) { paired.append($0) }
        try await waitForClientCondition(label: "the pairing") { paired.count == 1 }
        #expect(await transport.gaveCode.count == 1)
    }

    @Test("After the return from Settings, the page searches and pairs by itself [control:client-network-return]")
    func returnFromSettingsGoesOnByItself() async throws {
        let transport = CodeWatchingTransport()
        let script = NearbyScript()
        let store = Self.makeStore(script, transport: transport)
        await store.handleScenePhaseChange(.active)
        store.nearby.beat = .milliseconds(200)
        store.askForLocalNetwork()
        try await waitForClientCondition(label: "the search") { script.count == 1 }
        let attempt = PairingAttempt()
        var paired: [PairedHostRecord] = []
        let pages = HStack {
            WorkspaceRootView(store: store)
            PairingSheetView(store: store, camera: .ready, attempt: attempt) { paired.append($0) }
        }
        let code = try FirstRunPairingTests.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI()
        attempt.scanned(code, in: store) { paired.append($0) }
        script.send(.access(isAllowed: false))
        try await waitForClientCondition(label: "the refusal") { attempt.notice == .localNetworkOff }
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 804, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: pages)
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "a search of the page that comes back") { script.count == 2 }
            script.send(.access(isAllowed: true))
            try await waitForClientCondition(label: "the pairing") { paired.count == 1 }
        }
        #expect(await transport.gaveCode.count == 1)
    }

    @Test("A Mac that does not answer after a refusal names the network, also for typed details")
    func refusalNamesTheNetwork() async throws {
        let script = NearbyScript()
        let transport = CodeWatchingTransport(failure: .connectionFailed("NWError 65"))
        let store = Self.makeStore(script, transport: transport)
        store.askForLocalNetwork()
        try await waitForClientCondition(label: "the search") { script.count == 1 }
        script.send(.access(isAllowed: false))
        try await waitForClientCondition(label: "the refusal") { store.nearby.access == .refused }
        let attempt = PairingAttempt()
        attempt.start(.manual(ManualPairingInput(
            hostAddress: "lan://127.0.0.1:50000",
            portString: "",
            hostPublicKeyBase64URL: NoisePrivateKey().publicKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString
        )), in: store) { _ in }
        try await waitForClientCondition(label: "the reason") { attempt.notice == .localNetworkOff }
        attempt.tryAgainWithLocalNetwork(in: store) { _ in }
        #expect(attempt.isRunning)
        #expect(attempt.notice == nil)
        try await waitForClientCondition { !attempt.isRunning }
    }

    @Test("Details that the person changed after the refusal do not pair by themselves [control:client-network-edited]")
    func changedDetailsDoNotRunAgain() async throws {
        let script = NearbyScript()
        let transport = CodeWatchingTransport(failure: .connectionFailed("NWError 65"))
        let store = Self.makeStore(script, transport: transport)
        store.askForLocalNetwork()
        try await waitForClientCondition(label: "the search") { script.count == 1 }
        script.send(.access(isAllowed: false))
        try await waitForClientCondition(label: "the refusal") { store.nearby.access == .refused }
        let input = ManualPairingInput(
            hostAddress: "lan://127.0.0.1:50000",
            hostPublicKeyBase64URL: NoisePrivateKey().publicKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString
        )
        store.leftPages.pairing = PairingDraft(input: input, showsValues: true)
        let attempt = PairingAttempt()
        let page = PairingSheetView(store: store, camera: .ready, attempt: attempt) { _ in }
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: page)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            attempt.start(.manual(input), in: store) { _ in }
            try await waitForClientCondition(label: "the reason") { attempt.notice == .localNetworkOff }
            let tries = await transport.gaveCode.count

            try await waitForClientCondition(label: "the address") {
                Self.field(in: window, holding: input.hostAddress) != nil
            }
            let address = try #require(Self.field(in: window, holding: input.hostAddress))
            address.becomeFirstResponder()
            address.selectAll(nil)
            address.insertText("lan://127.0.0.1:50001")
            try await waitForClientCondition(label: "the new address") {
                store.leftPages.pairing?.input.hostAddress == "lan://127.0.0.1:50001"
            }

            store.searchAgainAfterRefusal()
            try await waitForClientCondition(label: "the next search") { script.count == 2 }
            script.send(.access(isAllowed: true))
            try await waitForClientCondition(label: "the end of the card") { attempt.notice == nil }
            #expect(!attempt.isRunning)
            #expect(await transport.gaveCode.count == tries)
        }
    }

    @Test(
        "Details that the person left do not pair by themselves [control:client-network-left]",
        arguments: [true, false]
    )
    func leftDetailsDoNotRunAgain(isLink: Bool) async throws {
        let script = NearbyScript()
        let transport = CodeWatchingTransport(failure: .connectionFailed("NWError 65"))
        let store = Self.makeStore(script, transport: transport)
        store.askForLocalNetwork()
        try await waitForClientCondition(label: "the search") { script.count == 1 }
        script.send(.access(isAllowed: false))
        try await waitForClientCondition(label: "the refusal") { store.nearby.access == .refused }
        let source: PairingAuthRetrySource = try isLink
            ? .link(FirstRunPairingTests.code(endpoints: ["lan://127.0.0.1:50000"]).encodeURI())
            : .manual(ManualPairingInput(
                hostAddress: "lan://127.0.0.1:50000",
                hostPublicKeyBase64URL: NoisePrivateKey().publicKey.base64URLString,
                preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString
            ))
        let attempt = PairingAttempt()
        attempt.start(source, in: store) { _ in }
        try await waitForClientCondition(label: "the reason") { attempt.notice == .localNetworkOff }

        attempt.changePage()
        attempt.tryAgainWithLocalNetwork(in: store) { _ in }
        #expect(!attempt.isRunning)
        #expect(attempt.notice == nil)
    }

    private static func field(in view: UIView, holding text: String) -> UITextField? {
        if let field = view as? UITextField, field.text == text {
            return field
        }
        return view.subviews.lazy.compactMap { Self.field(in: $0, holding: text) }.first
    }

    private static func makeStore(
        _ script: NearbyScript,
        defaults: UserDefaults? = nil,
        transport: CodeWatchingTransport = CodeWatchingTransport()
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            clock: { 1_900_000_000 },
            transportFactory: { _ in transport },
            networkPathMonitor: nil,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
        )
        store.nearby.events = script.events
        store.nearby.beat = .milliseconds(10)
        return store
    }

    private static func found(_ name: String) -> DiscoveredLocalHost {
        DiscoveredLocalHost(
            serviceName: name,
            domain: "local.",
            hostPublicKeyFingerprint: String(NoisePrivateKey().publicKey.hexString.prefix(16)),
            port: 47800,
            endpoint: .hostPort(host: "127.0.0.1", port: 47800)
        )
    }
}
