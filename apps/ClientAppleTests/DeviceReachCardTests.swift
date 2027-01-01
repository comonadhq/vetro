import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroClient

@Suite("One card for the Tailscale of this device", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct DeviceReachCardTests {
    @Test("An expired sign-in shows one card for all Macs [control:away-device-card]")
    func expiredSignInShowsOneCard() async throws {
        let store = try await Self.storeWithAnExpiredSignIn()
        #expect(store.pairedHosts.count == 2)
        #expect(store.macOfDeviceReach() != nil)
        #expect(store.pairedHosts.allSatisfy { store.awayCard(of: $0) == nil })
        let lines = try await recognizeRenderedLines(in: WorkspaceRootView(store: store), style: .light)
        let cards = Set(lines.filter { $0.text.contains("Renew Sign-In") }.map { ($0.midYFromTop * 50).rounded() })
        #expect(cards.count == 1, "\(lines)")
    }

    @Test("On an iPad, the page of a Mac shows the card about this Mac [control:away-device-page]")
    func expiredSignInShowsOnThePage() async throws {
        let store = try await Self.storeWithAnExpiredSignIn()
        #expect(store.macToOfferAway == nil)
        for mac in store.pairedHosts {
            let page = MacPageView(
                store: store,
                host: mac,
                isTyping: false,
                onOpen: { _ in },
                onOpenTailnetSignIn: { _ in }
            )
            let words = try await recognizeRenderedLines(
                in: page,
                size: CGSize(width: 740, height: 1000),
                style: .light
            ).map(\.text).joined(separator: " ")
            #expect(words.contains("Use \(mac.hostName) from anywhere"), "\(words)")
        }
    }

    private static func storeWithAnExpiredSignIn() async throws -> WorkspaceStore {
        let page = try #require(URL(string: "https://login.tailscale.com/a/7e57c0de"))
        let tailnet = try makeTestClientTailnet(
            driver: RecordingTailnetNodeDriver(savedStatus: expiredClientStatus(signInURL: page)),
            stateDirectory: makeNodeStateDirectoryWithStateFile().directory
        )
        let keychain = InMemoryClientKeychainBackend()
        let hosts = PairedHostStore(backend: keychain)
        for name in ["Studio Mac", "Office Mac"] {
            let address = name.replacing(" ", with: "-").lowercased()
            try await hosts.saveHost(PairedHostRecord(
                hostName: name,
                publicKeyHex: NoisePrivateKey().publicKey.hexString,
                endpoints: ["lan://127.0.0.1:9443", "ts://\(address).tail1a2b3.ts.net"],
                pairedAtUnixSeconds: 1,
                lastConnectedAtUnixSeconds: nil
            ))
        }
        let store = try ClientTailnetPageTests.makeStore(
            keychain: keychain,
            clientTailnet: tailnet,
            settings: makeIsolatedTailnetSettings(hasStoredSignIn: true)
        )
        await store.startDiscoveryAndLoad()
        var states = await tailnet.stateUpdates().makeAsyncIterator()
        try await store.receiveTailnetState(#require(await states.next()))
        return store
    }
}
