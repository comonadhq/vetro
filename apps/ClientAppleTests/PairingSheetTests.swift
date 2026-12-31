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

    @Test("A waiting code shows one card, and a typed failure stays on its page [control:client-pair-reason-shows]")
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

        let sheet = PairingSheetView(store: store, startPage: .manual, attempt: attempt) { _ in }
        let text = try await recognizeRenderedLines(in: sheet).map(\.text).joined(separator: " ")
        #expect(text.contains(String(localized: typed)))
        #expect(text.contains("You are not on the Wi-Fi of Studio Mac"), "\(text)")
        #expect(text.contains("Sign In to Tailscale"), "\(text)")
        #expect(attempt.notice(on: .scanner, isWaitingForTailscale: true) == nil)
        #expect(attempt.notice(on: .manual, isWaitingForTailscale: true) == .failure(typed))

        let scanner = PairingSheetView(store: store, camera: .ready, attempt: attempt) { _ in }
        let waiting = try await recognizeRenderedLines(in: scanner).map(\.text).joined(separator: " ")
        #expect(waiting.contains("You are not on the Wi-Fi of Studio Mac"), "\(waiting)")
        #expect(!waiting.contains("did not reach"), "\(waiting)")

        attempt.changePage()
        #expect(attempt.notice(on: .manual, isWaitingForTailscale: true) == nil)
    }

    @Test("A sign-in that took longer than the code ends with good news [control:client-pair-signed-in]")
    func lateSignInIsNoFailure() throws {
        let store = try join.makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings()
        )
        var pending = try PendingTailnetPairing(
            uri: "vetro://pair?old",
            hostPublicKeyHex: "aa",
            hostName: "Studio Mac",
            route: TailnetRoute(magicDNSName: "studio.tail1a2b3.ts.net"),
            signerLoginName: nil,
            expiresAtUnixSeconds: 0,
            deniedNodeLoginName: nil
        )
        let news = pending.newCodeNotice
        #expect(news == .progress("Signed in. Now scan the new code on your Mac."))
        pending.isPasted = true
        #expect(pending.newCodeNotice == .progress("Signed in. Now copy the new pairing link on your Mac."))
        let attempt = PairingAttempt()
        attempt.askForNewCode(after: "vetro://pair?old", because: news)
        #expect(attempt.notice == news)
        #expect(attempt.errorMessage == nil)
        #expect(attempt.scan == .looking)
        attempt.scanned("vetro://pair?old", in: store) { _ in }
        #expect(!attempt.isRunning)
    }

    @Test("A pasted link that waits for Tailscale shows the digits [control:client-pair-paste-waits]", arguments: [
        true, false
    ])
    func waitingLinkShowsTheDigits(isPasted: Bool) async throws {
        let (away, answering) = (
            CodeWatchingTransport(failure: .connectionFailed("timed out")), CodeWatchingTransport()
        )
        let isSignedIn = AtomicBox(false)
        let store = try join.makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transportFactory: { _ in isSignedIn.get() ? answering : away }
        )
        await store.startDiscoveryAndLoad()
        await store.handleScenePhaseChange(.active)
        let link = try ClientTailnetJoinTests.pairingURI(version: PairingPayload.currentVersion)
        _ = try? await store.pairWithQRURI(link, isPasted: isPasted)
        #expect(store.pendingTailnetPairing?.isPasted == isPasted)

        isSignedIn.set(true)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.makeKeyAndVisible()
            store.pairingEntry = PairingEntry()
            try await waitForClientCondition { window.rootViewController?.presentedViewController != nil }
            await store.signInToTailnet(deviceName: "iPhone 18 Pro")
            try await waitForClientCondition(timeout: .seconds(8), label: "the second try") {
                await !answering.gaveCode.isEmpty
            }
        }
        #expect(await answering.gaveCode == [isPasted])
        await store.disconnect(reason: "test complete")
    }

    @Test("With no local network, a code still offers Tailscale [control:client-pair-network-tailscale]")
    func refusedNetworkStillOffersTailscale() async throws {
        let script = NearbyScript()
        let store = try join.makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: RecordingRouteTransport(failHosts: ["192.168.1.20": .connectionFailed("NWError 65")])
        )
        store.nearby.events = script.events
        store.nearby.beat = .milliseconds(10)
        store.askForLocalNetwork()
        try await waitForClientCondition(label: "the search") { script.count == 1 }
        script.send(.access(isAllowed: false))
        try await waitForClientCondition(label: "the refusal") { store.nearby.access == .refused }

        let code = try ClientTailnetJoinTests.pairingURI(version: PairingPayload.currentVersion)
        await #expect(throws: ClientPairingError.localNetworkOff) { try await store.pairWithQRURI(code) }
        #expect(store.pendingTailnetPairing != nil)
        let attempt = PairingAttempt()
        attempt.askForNewCode(after: "vetro://pair?old", because: .localNetworkOff)
        #expect(attempt.notice(on: .scanner, isWaitingForTailscale: true) == .localNetworkOff)

        let payload = try QRScannerAdapter.parseQRURI(code, nowUnixSeconds: 1500)
        let tailscaleOnly = try PairingPayload(
            hostPublicKey: payload.hostPublicKey,
            preSharedKey: payload.preSharedKey,
            expiresAtUnixSeconds: 2000,
            endpoints: [studioTailnetEndpoint],
            hostName: "Studio Mac"
        )
        let named = ClientPairingError.unreached.named(for: .qr(tailscaleOnly), with: .refused)
        #expect(named == .unreached)
        #expect(ClientPairingError.unreached.named(for: .qr(payload), with: .refused) == .localNetworkOff)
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
