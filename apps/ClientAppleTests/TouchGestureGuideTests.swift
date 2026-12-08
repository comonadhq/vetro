import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import Testing
@testable import VetroClient

@Suite("Touch Gesture Catalog and First-Run Guide")
struct TouchGestureGuideTests {
    @Test(
        "Gesture catalog matches what the Client engine sends [control:gesture-catalog-matches-engine]"
    )
    func catalogMatchesEngineCapabilities() {
        let entries = TouchGestureCatalog.allEntries
        #expect(entries.contains { $0.capability == .twoFingerScrollWithMomentum })
        #expect(entries.contains { $0.capability == .pinchMacContent })
        #expect(entries.contains { $0.capability == .pinchLocalZoom })

        struct CatalogSwipe {
            let fingers: SwipeFingers
            let direction: SwipeDirection
            let action: SystemAction
        }
        let swipeEntries = entries.compactMap { entry -> CatalogSwipe? in
            guard case let .swipe(fingers, direction, action) = entry.capability else {
                return nil
            }
            return CatalogSwipe(fingers: fingers, direction: direction, action: action)
        }
        #expect(swipeEntries.count == 6)

        for swipe in swipeEntries {
            let delta = Self.delta(for: swipe.direction)
            let outcome = TrackpadGestureEngine.detectSwipe(
                fingers: swipe.fingers,
                from: CGPoint(x: 200, y: 200),
                to: CGPoint(x: 200 + delta.dx, y: 200 + delta.dy)
            )
            #expect(outcome == .action(swipe.action), "Catalog mismatch for \(swipe.fingers) \(swipe.direction)")
        }

        for direction in SwipeDirection.allCases {
            for fingers in [SwipeFingers.three, SwipeFingers.four] {
                let delta = Self.delta(for: direction)
                let outcome = TrackpadGestureEngine.detectSwipe(
                    fingers: fingers,
                    from: CGPoint(x: 200, y: 200),
                    to: CGPoint(x: 200 + delta.dx, y: 200 + delta.dy)
                )
                let catalogAction = TouchGestureCatalog.swipeAction(for: fingers, direction: direction)
                let expectedOutcome: SwipeOutcome = catalogAction.map { .action($0) } ?? .none
                #expect(outcome == expectedOutcome)
            }
        }

        for entry in entries {
            #expect(!String(localized: entry.title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!String(localized: entry.gesture).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!String(localized: entry.spokenLabel).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @MainActor
    @Test(
        "First Session shows guide, persists dismissal, and deck opens list [control:gesture-guide-first-run-lifecycle]"
    )
    func firstSessionShowsGuideThenStaysDismissedAndListReopens() async throws {
        let suiteName = "vetro.test.gesture-guide.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )

        let firstStore = try await makeConnectedStore(host: host, defaults: defaults)
        #expect(firstStore.activeGestureSheet == .firstRunGuide)
        #expect(!firstStore.hasDismissedGestureGuide)

        firstStore.dismissGestureSheet(markFirstRunDismissed: false)
        #expect(firstStore.activeGestureSheet == nil)
        #expect(!firstStore.hasDismissedGestureGuide)

        firstStore.presentGestureGuideIfNeededForConnectedSession()
        #expect(firstStore.activeGestureSheet == .firstRunGuide)

        firstStore.dismissGestureSheet(markFirstRunDismissed: true)
        #expect(firstStore.activeGestureSheet == nil)
        #expect(firstStore.hasDismissedGestureGuide)

        firstStore.openGestureList()
        #expect(firstStore.activeGestureSheet == .gestureList)
        firstStore.dismissGestureSheet(markFirstRunDismissed: true)
        #expect(firstStore.activeGestureSheet == nil)
        await firstStore.disconnect(reason: "first session done")

        let secondStore = try await makeConnectedStore(host: host, defaults: defaults)
        #expect(secondStore.hasDismissedGestureGuide)
        #expect(secondStore.activeGestureSheet == nil)

        secondStore.openGestureList()
        #expect(secondStore.activeGestureSheet == .gestureList)
        await secondStore.disconnect(reason: "second session done")
    }

    @MainActor
    private func makeConnectedStore(host: PairedHostRecord, defaults: UserDefaults) async throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = GatedOrderTransport(pauseFirstInput: false)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            productivityConfig: ClientProductivityConfiguration(gestureGuideDefaults: defaults)
        )
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.connect(to: host)

        let deadline = ContinuousClock.now + .seconds(2)
        while !store.connectionState.isConnected, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.connectionState.isConnected)
        return store
    }

    private static func delta(for direction: SwipeDirection) -> CGVector {
        switch direction {
        case .up: CGVector(dx: 0, dy: -64)
        case .down: CGVector(dx: 0, dy: 64)
        case .left: CGVector(dx: -64, dy: 0)
        case .right: CGVector(dx: 64, dy: 0)
        }
    }
}
