import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("Only a person at the device sees the Mac", .serialized)
struct AppSwitcherCoverTests {
    @Test("Each inactive moment covers a paired Mac, also with App Lock off [control:app-switcher-cover]")
    func eachInactiveMomentCoversTheWindow() async throws {
        let store = try await Self.makeStore(macs: [PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: ["lan://192.168.1.97:47800"],
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )])
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            window.rootViewController = UIViewController()
            window.makeKeyAndVisible()
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(window.subviews.last?.accessibilityIdentifier == "vetro.windowPrivacyCover")
            _ = store.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            #expect(!store.privacyCoverCoordinator.hasInstalledCover)

            store.macUnlockState.isAwaitingHostResult = true
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
            _ = store.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])

            store.macUnlockState.isAuthenticating = true
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(!store.privacyCoverCoordinator.hasInstalledCover)
            store.macUnlockState.isAuthenticating = false
            store.endBiometricPrompt(ownerApproved: true)
            #expect(!store.privacyCoverCoordinator.hasInstalledCover)
            store.endBiometricPrompt(ownerApproved: false)
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
        }
    }

    @Test("A Mac that waits for Tailscale also gets the cover [control:app-switcher-waiting-mac]")
    func waitingMacGetsTheCover() async throws {
        let store = try await Self.makeStore()
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            window.isHidden = false
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(!store.privacyCoverCoordinator.hasInstalledCover)
            store.pendingTailnetPairing = try PendingTailnetPairing(
                uri: "vetro://pair",
                hostPublicKeyHex: String(repeating: "a", count: 64),
                hostName: "Studio Mac",
                route: TailnetRoute.parse(studioTailnetEndpoint),
                signerLoginName: nil,
                expiresAtUnixSeconds: 2000,
                deniedNodeLoginName: nil
            )
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
        }
    }

    @Test(
        "With no Mac, a chosen cover shows and the level Relaxed adds none [control:app-switcher-chosen-cover]",
        arguments: CoverStrength.allCases
    )
    func chosenCoverNeedsNoMac(cover: CoverStrength) async throws {
        let store = try await Self.makeStore()
        var next = store.privacyChoice
        next.cover = cover
        #expect(await store.setPrivacy(next))
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            window.isHidden = false
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(store.privacyCoverCoordinator.hasInstalledCover == (cover != .soft))
        }
    }

    @Test(
        "Pair Mac gets the cover, but not behind the camera question [control:app-switcher-pair-page]",
        arguments: [false, true]
    )
    func pairPageGetsTheCover(isCameraQuestionDue: Bool) async throws {
        let store = try await Self.makeStore()
        store.firstScreen.isCameraQuestionDue = { isCameraQuestionDue }
        store.pairingEntry = PairingEntry()
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            window.isHidden = false
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(store.privacyCoverCoordinator.hasInstalledCover == !isCameraQuestionDue)
        }
    }

    @Test("The screen stays on only while the Mac picture shows [control:session-screen-on]")
    func screenStaysOnWhileTheMacShows() async throws {
        let lock = FaceIDLockController(
            authPort: FixedBiometryFixturePort(biometry: .faceID),
            preferences: InMemoryClientPreferenceBackend()
        )
        lock.enableLock()
        let phone = try await makeDisplayFocusClientFixture(lock: lock)
        let store = phone.store
        var requests: [Bool] = []
        store.setScreenStaysOn = { requests.append($0) }
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "on") { requests == [true] }
            store.holdScreen(for: .pairing, true)
            store.holdScreen(for: .pairing, false)
            #expect(requests == [true])

            await store.handleScenePhaseChange(.background)
            try await waitForClientCondition(label: "off behind App Lock") { requests == [true, false] }
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("The end of a Session gives the screen back to iOS [control:session-screen-off]")
    func endOfASessionGivesTheScreenBack() async throws {
        let store = try await makeDisplayFocusClientFixture().store
        var requests: [Bool] = []
        store.setScreenStaysOn = { requests.append($0) }
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "on") { requests == [true] }
            await store.disconnect(reason: "test complete")
            try await waitForClientCondition(label: "off after the Session") { requests == [true, false] }
        }
    }

    private static func makeStore(macs: [PairedHostRecord] = []) async throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        for mac in macs {
            try await hostStore.saveHost(mac)
        }
        let store = try WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            tailnetSettings: makeIsolatedTailnetSettings(),
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        return store
    }
}
