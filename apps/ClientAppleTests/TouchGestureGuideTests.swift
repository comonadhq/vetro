import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Touch Gesture Catalog")
struct TouchGestureGuideTests {
    @Test(
        "Gesture catalog matches what the Client engine sends [control:gesture-catalog-matches-engine]"
    )
    func catalogMatchesEngineCapabilities() {
        let entries = TouchGestureCatalog.allEntries
        #expect(entries.contains { $0.capability == .twoFingerScrollWithMomentum })
        #expect(entries.contains { $0.capability == .pinchMacContent })
        #expect(entries.contains { $0.capability == .spaceMouseButton })
        #expect(entries.contains { $0.capability == .pinchLocalZoom })

        struct CatalogSwipe {
            let fingers: SwipeFingers
            let direction: SwipeDirection
            let action: SystemAction
        }
        let swipeEntries = entries.flatMap { entry -> [CatalogSwipe] in
            guard case let .swipe(fingerOptions, direction, action) = entry.capability else {
                return []
            }
            return fingerOptions.map { fingers in
                CatalogSwipe(fingers: fingers, direction: direction, action: action)
            }
        }
        #expect(swipeEntries.count == 8)

        for swipe in swipeEntries {
            let delta = Self.delta(for: swipe.direction)
            let outcome = TrackpadGestureEngine.detectSwipe(
                fingers: swipe.fingers,
                from: CGPoint(x: 200, y: 200),
                to: CGPoint(x: 200 + delta.dx, y: 200 + delta.dy)
            )
            #expect(outcome == .action(swipe.action), "Catalog mismatch for \(swipe.fingers) \(swipe.direction)")
        }
    }

    @MainActor
    @Test("The list of gestures opens over the workspace, and App Lock closes it [control:gesture-list-opens]")
    func gestureListOpensAndAppLockClosesIt() async throws {
        let lock = FaceIDLockController(authPort: OpenAuthPort(), preferences: InMemoryClientPreferenceBackend())
        lock.enableLock()
        let store = FirstRunPairingTests.makeStore(transport: CodeWatchingTransport(), lock: lock)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = root
            window.makeKeyAndVisible()
            store.openGestureList()
            try await waitForClientCondition(label: "the list") { root.presentedViewController != nil }
            await store.handleScenePhaseChange(.background)
            await store.handleScenePhaseChange(.active)
            try await waitForClientCondition(label: "no list") { root.presentedViewController == nil }
            #expect(!store.isGestureListPresented)
        }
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
