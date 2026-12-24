import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("Pairing sheet and Session", .serialized)
struct PairingSheetTests {
    private let join = ClientTailnetJoinTests()

    @Test(
        "An answer from the Mac shows its reason and no Tailscale sign-in [control:client-pair-answer]",
        arguments: [
            (NetworkAdapterError.hostBusy, ClientPairingError.refused(.busy)),
            (.pairingTokenReplayed, .expiredPayload)
        ]
    )
    func answerOfTheMacShowsItsReason(answer: NetworkAdapterError, failure: ClientPairingError) async throws {
        let store = try join.makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: RecordingRouteTransport(failHosts: ["192.168.1.20": answer])
        )
        await #expect(throws: failure) {
            try await store.pairWithQRURI(ClientTailnetJoinTests.pairingURI(version: PairingPayload.currentVersion))
        }
        #expect(store.pendingTailnetPairing == nil)
    }

    @Test("A pairing in the open sheet opens the Session with no tap [control:client-pair-root]")
    func pairingInTheSheetOpensTheSession() async throws {
        let transport = RecordingRouteTransport(failHosts: ["192.168.1.20": .connectionFailed("timed out")])
        let store = try join.makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: transport
        )
        await store.startDiscoveryAndLoad()
        await store.handleScenePhaseChange(.active)
        _ = try? await store.pairWithQRURI(ClientTailnetJoinTests.pairingURI(version: PairingPayload.currentVersion))
        #expect(store.pendingTailnetPairing != nil)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.makeKeyAndVisible()
            store.pairingEntry = PairingEntry()
            try await waitForClientCondition { window.rootViewController?.presentedViewController != nil }
            await store.signInToTailnet(deviceName: "iPhone 18 Pro")

            try await waitForClientCondition(timeout: .seconds(8), label: "the Session") {
                await !transport.connectAttempts.isEmpty
            }
            #expect(store.pairedHosts.count == 1)
            #expect(store.pairingEntry == nil)
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("A closed sheet forgets the code that waits for Tailscale [control:client-pair-close-forgets]")
    func closedSheetForgetsTheWaitingCode() async throws {
        let transport = RecordingRouteTransport(failHosts: ["192.168.1.20": .connectionFailed("timed out")])
        let store = try join.makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: transport
        )
        await store.startDiscoveryAndLoad()
        _ = try? await store.pairWithQRURI(ClientTailnetJoinTests.pairingURI(version: PairingPayload.currentVersion))
        #expect(store.pendingTailnetPairing != nil)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.makeKeyAndVisible()
            store.pairingEntry = PairingEntry()
            try await waitForClientCondition { window.rootViewController?.presentedViewController != nil }
            store.pairingEntry = nil
            try await waitForClientCondition(label: "no waiting code") { store.pendingTailnetPairing == nil }
        }
    }

    @Test("App Lock closes the scanner, and no Session opens after the unlock [control:client-pair-lock]")
    func appLockClosesTheScanner() async throws {
        let transport = CodeWatchingTransport(isHeld: true)
        let store = try join.makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transportFactory: { _ in transport }
        )
        await store.startDiscoveryAndLoad()
        await store.handleScenePhaseChange(.active)
        store.faceIDLockController.enableLock()
        let uri = try ClientTailnetJoinTests.pairingURI(version: PairingPayload.currentVersion)
        store.pendingTailnetPairing = try store.pendingTailnetPairing(
            after: .unreached,
            uri: uri,
            payload: QRScannerAdapter.parseQRURI(uri, nowUnixSeconds: 1500)
        )

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = root
            window.makeKeyAndVisible()
            store.pairingEntry = PairingEntry()
            try await waitForClientCondition(label: "the scanner") { root.presentedViewController != nil }
            await store.signInToTailnet(deviceName: "iPhone 18 Pro")
            try await waitForClientCondition(label: "the pairing") { await transport.gaveCode.count == 1 }

            await store.handleScenePhaseChange(.background)
            await store.handleScenePhaseChange(.active)
            try await waitForClientCondition(label: "no scanner") { root.presentedViewController == nil }
            await transport.release()
            #expect(await store.faceIDLockController.unlockSession())
            try await Task.sleep(for: .milliseconds(500))
            #expect(root.presentedViewController == nil)
            #expect(store.pairingEntry == nil)
            #expect(await transport.connectCount == 0)
        }
    }
}
