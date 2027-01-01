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
@Suite("A page that a lock closes returns after the unlock", .serialized, .timeLimit(.minutes(1)))
struct PagesOverLockTests {
    private let join = ClientTailnetJoinTests()
    private let typed = PairingDraft(
        input: ManualPairingInput(hostAddress: "studio.example.com", portString: "47800", hostName: "Studio"),
        showsValues: true
    )

    @Test("After the unlock, Enter Details has its values and pairs nothing [control:client-pair-lock-typed]")
    func typedValuesReturn() async throws {
        let transport = CodeWatchingTransport(isHeld: true)
        let store = try makeStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            transport: transport
        )
        try await withEnterDetails(of: store) { root in
            let uri = try ClientTailnetJoinTests.pairingURI(version: PairingPayload.currentVersion)
            store.pendingTailnetPairing = try store.pendingTailnetPairing(
                after: .unreached,
                uri: uri,
                payload: QRScannerAdapter.parseQRURI(uri, nowUnixSeconds: 1500)
            )
            await store.signInToTailnet(deviceName: "iPhone 18 Pro")
            try await waitForClientCondition(label: "the pairing") { await transport.gaveCode.count == 1 }

            await store.handleScenePhaseChange(.background)
            try await waitForClientCondition(timeout: .seconds(8), label: "no page behind the lock") {
                root.presentedViewController == nil
            }
            await transport.release()
            await store.handleScenePhaseChange(.active)
            try await unlock(store)
            try await waitForThePage(over: root)

            let page = try #require(root.presentedViewController)
            let text = try recognizedText(in: page.view)
            #expect(text.contains("studio.example.com"), "\(text)")
            #expect(store.leftPages.pairing == typed)
            #expect(store.pendingTailnetPairing == nil)
            #expect(await transport.gaveCode.count == 1)
            #expect(await transport.connectCount == 0)
            #expect(!store.connectionState.isConnected)
        }
    }

    @Test("A closed sheet leaves no typed value [control:client-pair-draft-ends]")
    func closedSheetLeavesNothing() async throws {
        let store = try makeStore(driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()))
        try await withEnterDetails(of: store) { root in
            store.pairingEntry = nil
            try await waitForClientCondition(timeout: .seconds(8), label: "the end of the draft") {
                root.presentedViewController == nil && store.leftPages.pairing == nil
            }

            store.pairingEntry = PairingEntry()
            try await waitForThePage(over: root)
            #expect(store.leftPages.pairing == nil)
        }
    }

    @Test("After the unlock, the Tailscale sheet is there and starts one new sign-in [control:tailnet-lock-returns]")
    func tailscaleSheetReturns() async throws {
        let driver = signedOutDriver()
        let store = try makeStore(driver: driver)
        try await expectOneNewSignIn(afterALockOf: store, driver: driver) { _ in
            store.tailnetSignInSheet = .signIn(mac: nil)
        } isBack: {
            store.tailnetSignInSheet == .signIn(mac: nil)
        }
    }

    @Test(
        "After the unlock, Use It Anywhere is at its sign-in again [control:away-lock-returns]",
        arguments: FullRun.isOn ? [false, true] : [false]
    )
    func awaySignInReturns(isInMacDetails: Bool) async throws {
        let driver = signedOutDriver()
        let store = try makeStore(driver: driver)
        let mac = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: ["lan://192.168.1.97:47800", "ts://studio.tail1234.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(mac)
        let signIn: WorkspacePage = isInMacDetails ? .macDetails(mac) : .macDetailsPage(mac, .awaySignIn)
        try await expectOneNewSignIn(afterALockOf: store, driver: driver) { root in
            if isInMacDetails {
                store.leftPages.macDetails = .awaySignIn
            } else {
                store.openAwayPage(of: mac)
                try await waitForThePage(over: root)
                #expect(await signIns(of: driver) == 0)
            }
            store.openPage = signIn
        } isBack: {
            store.openPage == signIn
        }
    }

    private func expectOneNewSignIn(
        afterALockOf store: WorkspaceStore,
        driver: RecordingTailnetNodeDriver,
        open: @MainActor (UIViewController) async throws -> Void,
        isBack: @MainActor () -> Bool
    ) async throws {
        await store.startDiscoveryAndLoad()
        await store.handleScenePhaseChange(.active)
        try await TestWindowLease.withWindow(frame: .phoneWindow, animationSpeed: 10) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await open(root)
            try await waitForClientCondition(timeout: .seconds(8), label: "the first sign-in") {
                await signIns(of: driver) == 1
            }
            try await waitForThePage(over: root)

            store.faceIDLockController.enableLock()
            await store.handleScenePhaseChange(.background)
            try await waitForClientCondition(timeout: .seconds(8), label: "no page behind the lock") {
                root.presentedViewController == nil
            }
            #expect(await signIns(of: driver) == 1)
            await store.handleScenePhaseChange(.active)
            try await unlock(store)
            try await waitForThePage(over: root)
            try await waitForClientCondition(timeout: .seconds(8), label: "the new sign-in") {
                await signIns(of: driver) == 2
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(await signIns(of: driver) == 2)
            #expect(isBack())
        }
    }

    private func signedOutDriver() -> RecordingTailnetNodeDriver {
        RecordingTailnetNodeDriver(savedStatus: TailnetNodeStatus(
            backendState: .needsLogin,
            signInURL: URL(string: "https://login.example.com/a/7e57c0de"),
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        ))
    }

    private func signIns(of driver: RecordingTailnetNodeDriver) async -> Int {
        await driver.calls.count { $0 == .beginInteractiveLogin }
    }

    private func makeStore(
        driver: RecordingTailnetNodeDriver,
        transport: CodeWatchingTransport = CodeWatchingTransport()
    ) throws -> WorkspaceStore {
        try join.makeJoinStore(
            driver: driver,
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transportFactory: { _ in transport }
        )
    }

    private func withEnterDetails(
        of store: WorkspaceStore,
        _ body: @MainActor (UIViewController) async throws -> Void
    ) async throws {
        await store.startDiscoveryAndLoad()
        store.faceIDLockController.enableLock()
        await store.handleScenePhaseChange(.background)
        store.pairingEntry = PairingEntry()
        store.leftPages.pairing = typed
        try await TestWindowLease.withWindow(frame: .phoneWindow, animationSpeed: 10) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            await store.handleScenePhaseChange(.active)
            try await unlock(store)
            try await waitForThePage(over: root)
            #expect(store.leftPages.pairing == typed)
            try await body(root)
        }
    }

    private func unlock(_ store: WorkspaceStore) async throws {
        try await waitForClientCondition(label: "the unlock") {
            if store.faceIDLockController.isLocked { await store.unlockWithFaceID() } else { true }
        }
    }

    private func waitForThePage(over root: UIViewController) async throws {
        try await waitForClientCondition(timeout: .seconds(8), label: "the pairing sheet") {
            root.presentedViewController?.isBeingPresented == false
        }
        try await Task.sleep(for: .milliseconds(30))
    }
}
