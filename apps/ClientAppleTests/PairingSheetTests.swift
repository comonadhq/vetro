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

    @Test("The reason of a failure shows above the Tailscale sign-in [control:client-pair-reason-shows]")
    func reasonShowsAboveTheSignIn() async throws {
        let store = try join.makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings()
        )
        let uri = try ClientTailnetJoinTests.pairingURI(version: PairingPayload.currentVersion)
        store.pendingTailnetPairing = try store.pendingTailnetPairing(
            after: .unreached,
            uri: uri,
            payload: QRScannerAdapter.parseQRURI(uri, nowUnixSeconds: 1500)
        )
        let attempt = PairingAttempt()
        attempt.start(.manual(ManualPairingInput()), in: store) { _ in }
        try await waitForClientCondition { !attempt.isRunning }
        let typed = try #require(attempt.errorMessage)
        let unreached = ClientPairingError.unreached.userMessage

        let sheet = PairingSheetView(store: store, startPage: .manual, attempt: attempt) { _ in }
        let text = try await recognizeRenderedLines(in: sheet).map(\.text).joined(separator: " ")
        #expect(text.contains(String(localized: typed)))
        #expect(text.localizedCaseInsensitiveContains("Sign in to your tailnet"))
        #expect(attempt.notice(on: .scanner, waiting: store.pendingTailnetPairing) == unreached)

        attempt.changePage()
        #expect(attempt.notice(on: .manual, waiting: store.pendingTailnetPairing) == unreached)
        #expect(attempt.notice(on: .manual, waiting: nil) == nil)
    }

    @Test("The camera sends nothing while a code waits for Tailscale [control:client-pair-waiting-camera]")
    func cameraWaitsWithTheCode() async throws {
        let transport = CodeWatchingTransport()
        let store = try join.makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transportFactory: { _ in transport }
        )
        let uri = try ClientTailnetJoinTests.pairingURI(version: PairingPayload.currentVersion)
        let waiting = try store.pendingTailnetPairing(
            after: .unreached,
            uri: uri,
            payload: QRScannerAdapter.parseQRURI(uri, nowUnixSeconds: 1500)
        )
        store.pendingTailnetPairing = waiting
        let attempt = PairingAttempt()
        attempt.scanned(uri, in: store) { _ in }
        #expect(!attempt.isRunning)
        #expect(store.pendingTailnetPairing == waiting)

        attempt.showCameraError(ClientPairingError.unreached.userMessage)
        attempt.lookAgain(in: store)
        #expect(store.pendingTailnetPairing == nil)
        #expect(attempt.errorMessage == nil)
        attempt.scanned(uri, in: store) { _ in }
        try await waitForClientCondition { !attempt.isRunning }
        #expect(await transport.gaveCode.count == 1)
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
