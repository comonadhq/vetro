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
    func validateWindow(_ geometry: WindowInputGeometry, target: WindowValidationTarget) -> WindowInputValidation {
        let snapshots = Self.captureOnScreenWindows()
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let currentPointer = Self.currentSystemPointer()
        return Self.evaluate(
            windows: snapshots,
            frontmostPID: frontmostPID,
            currentPointer: currentPointer,
            geometry: geometry,
            target: target
        )
    }

    static func evaluate(
        windows: [SystemWindowSnapshot],
        frontmostPID: Int32?,
        currentPointer: GlobalPointerPoint? = nil,
        geometry: WindowInputGeometry,
        target: WindowValidationTarget
    ) -> WindowInputValidation {
        guard let targetWindow = windows.first(where: {
            $0.layer == 0
                && $0.windowID == geometry.identity.windowID
                && $0.ownerPID == geometry.identity.ownerPID
        }) else {
            return .unavailable
        }
        guard boundsMatch(targetWindow.bounds, expected: geometry.windowFrameGlobalPoints) else {
            return .geometryChanged
        }
        switch target {
        case let .pointer(point):
            return validateTopmostWindow(at: point, in: windows, expected: geometry.identity)
        case .currentPointer:
            guard let currentPointer else {
                return .occluded
            }
            return validateTopmostWindow(at: currentPointer, in: windows, expected: geometry.identity)
        case .frontmostApplication:
            guard frontmostPID == geometry.identity.ownerPID else {
                return .notFrontmost
            }
            return .valid
        }
    }

    private static func validateTopmostWindow(
        at point: GlobalPointerPoint,
        in windows: [SystemWindowSnapshot],
        expected identity: WindowIdentity
    ) -> WindowInputValidation {
        let cgPoint = CGPoint(x: point.x, y: point.y)
        guard let topmost = windows.first(where: { $0.bounds.contains(cgPoint) }),
              topmost.windowID == identity.windowID,
              topmost.ownerPID == identity.ownerPID
        else {
            return .occluded
        }
        return .valid
    }

    private static func currentSystemPointer() -> GlobalPointerPoint? {
        guard let location = CGEvent(source: nil)?.location else {
            return nil
        }
        return GlobalPointerPoint(x: Double(location.x), y: Double(location.y))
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
