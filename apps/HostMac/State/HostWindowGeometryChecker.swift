import AppKit
import CoreGraphics
import CoreProtocol
import Foundation
import InputEngine

struct SystemWindowSnapshot: Equatable, Sendable {
    let windowID: UInt32
    let ownerPID: Int32
    let layer: Int
    let bounds: CGRect
}

struct SystemWindowGeometryChecker: LiveWindowGeometryChecking {
    func validateWindow(_ geometry: WindowInputGeometry, at point: GlobalPointerPoint?) -> WindowInputValidation {
        let snapshots = Self.captureOnScreenWindows()
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return Self.evaluate(
            windows: snapshots,
            frontmostPID: frontmostPID,
            geometry: geometry,
            at: point
        )
    }

    static func evaluate(
        windows: [SystemWindowSnapshot],
        frontmostPID: Int32?,
        geometry: WindowInputGeometry,
        at point: GlobalPointerPoint?
    ) -> WindowInputValidation {
        let normalWindows = windows.filter { $0.layer == 0 }
        guard let target = normalWindows.first(where: {
            $0.windowID == geometry.identity.windowID && $0.ownerPID == geometry.identity.ownerPID
        }) else {
            return .unavailable
        }
        guard boundsMatch(target.bounds, expected: geometry.windowFrameGlobalPoints) else {
            return .geometryChanged
        }
        if let point {
            let cgPoint = CGPoint(x: point.x, y: point.y)
            guard let topmost = normalWindows.first(where: { $0.bounds.contains(cgPoint) }),
                  topmost.windowID == geometry.identity.windowID,
                  topmost.ownerPID == geometry.identity.ownerPID
            else {
                return .occluded
            }
            return .valid
        }
        guard frontmostPID == geometry.identity.ownerPID else {
            return .notFrontmost
        }
        return .valid
    }

    private static func boundsMatch(_ actual: CGRect, expected: SurfaceRect) -> Bool {
        abs(Double(actual.origin.x) - expected.x) <= 1.0
            && abs(Double(actual.origin.y) - expected.y) <= 1.0
            && abs(Double(actual.size.width) - expected.width) <= 1.0
            && abs(Double(actual.size.height) - expected.height) <= 1.0
    }

    private static func captureOnScreenWindows() -> [SystemWindowSnapshot] {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }
        var snapshots: [SystemWindowSnapshot] = []
        snapshots.reserveCapacity(list.count)
        for entry in list {
            guard let idNumber = entry[kCGWindowNumber as String] as? NSNumber,
                  let pidNumber = entry[kCGWindowOwnerPID as String] as? NSNumber,
                  let layerNumber = entry[kCGWindowLayer as String] as? NSNumber,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary
            else {
                continue
            }
            var rect = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDict as CFDictionary, &rect),
                  rect.width > 0,
                  rect.height > 0
            else {
                continue
            }
            snapshots.append(SystemWindowSnapshot(
                windowID: idNumber.uint32Value,
                ownerPID: pidNumber.int32Value,
                layer: layerNumber.intValue,
                bounds: rect
            ))
        }
        return snapshots
    }
}
