import CoreProtocol
import Foundation
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("The sample Mac leaves nothing behind", .serialized, .timeLimit(.minutes(1)))
struct SampleIsolationTests {
    private static let splitKey = "workspace.split.pictureShare"

    @Test("A full visit changes no saved value, no history and no widget [control:sample-isolation]")
    func visitChangesNothing() async throws {
        let dials = Mutex(0)
        let reloads = Mutex(0)
        let (keychain, billing) = (InMemoryClientKeychainBackend(), CountingStoreKitClient())
        let live = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: billing),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            transportFactory: { key in
                dials.withLock { $0 += 1 }
                return LiveClientTransportSession(clientStaticKey: key)
            },
            networkPathMonitor: nil,
            onReloadWidgetTimelines: { reloads.withLock { $0 += 1 } }
        )
        let before = Self.savedValues()
        live.openSample()
        let visit = try #require(live.firstScreen.sample)
        let store = visit.store
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(
                rootView: SampleMacView(visit: visit, isPadOverride: false)
            )
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await waitForClientCondition(label: "the picture of the real layer") {
                store.readyInputSurfaceRevision == 1
            }
            store.tapOnScreenKey(scancode: 0x00)
            for tool in [ScreenTool.touch, .pointer, .keyboard, .split] {
                store.selectScreenTool(tool)
            }
            store.closeGuideCard()
            store.setDictationLanguages(DictationLanguages())
            store.openPage = .ownMac
            try await Task.sleep(for: .milliseconds(300))
            store.openPage = nil
            #expect(billing.callCount == 0)
            _ = live.applyScenePhaseChangeSynchronously(.background, targetWindows: [window])
            _ = live.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
        }
        let saved = visit.defaults
        saved.set(0.5, forKey: Self.splitKey)
        live.endSample()

        #expect(Self.savedValues() == before)
        #expect(saved.persistentDomain(forName: SampleVisit.defaultsName)?.isEmpty != false)
        #expect(dials.withLock { $0 } == 0)
        #expect(reloads.withLock { $0 } == 0)
        #expect(live.history.entries.isEmpty)
        #expect(live.connectionState == .disconnected)
        #expect(live.touchAndToolbar.practice == nil && !live.touchAndToolbar.hasEndedPractice)
        #expect(try await live.hostStore.loadHosts().isEmpty)
    }

    @Test("The divider of the sample uses the place of the visit, not of the app [control:sample-split-place]")
    func dividerUsesThePlaceOfTheVisit() async throws {
        let (live, visit) = try await SampleVisitTests.open()
        let before = Self.savedValues()
        let size = CGSize(width: 1376, height: 1032)
        visit.store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        func shownShare() -> CGFloat {
            (visit.store.deviceDisplay.fit?.region.height ?? 0) / size.height
        }
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: size)) { window in
            window.rootViewController = UIHostingController(rootView: SampleMacView(visit: visit, isPadOverride: true))
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await waitForClientCondition(label: "the standard size") { shownShare() > 0.55 }
            try await waitForClientCondition(label: "the size of the visit") {
                visit.defaults.set(0.5, forKey: Self.splitKey)
                return abs(shownShare() - 0.5) < 0.01
            }
        }
        live.endSample()
        #expect(Self.savedValues() == before)
        #expect(visit.defaults.object(forKey: Self.splitKey) == nil)
    }

    private static func savedValues() -> NSDictionary {
        let name = Bundle.main.bundleIdentifier ?? ""
        return (UserDefaults.standard.persistentDomain(forName: name) ?? [:]) as NSDictionary
    }
}
