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

    private static func delta(for direction: SwipeDirection) -> CGVector {
        switch direction {
        case .up: CGVector(dx: 0, dy: -64)
        case .down: CGVector(dx: 0, dy: 64)
        case .left: CGVector(dx: -64, dy: 0)
        case .right: CGVector(dx: 64, dy: 0)
        }
    }
}
