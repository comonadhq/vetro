import Foundation
#if os(macOS)
    import ApplicationServices
    import Carbon.HIToolbox
    import CoreGraphics
#endif

public protocol AccessibilityPermissionChecking: Sendable {
    func isAccessibilityTrusted() -> Bool
    func requestAccessibility()
}

public extension AccessibilityPermissionChecking {
    func requestAccessibility() {}
}

public protocol InputSessionSecurityChecking: Sendable {
    func isScreenLocked() -> Bool
    func isSecureEventInputEnabled() -> Bool
}

public protocol ScreenRecordingPermissionChecking: Sendable {
    func isScreenRecordingGranted() -> Bool
    func requestScreenRecording()
}

public extension ScreenRecordingPermissionChecking {
    func requestScreenRecording() {}
}

public struct SystemAccessibilityPermissionChecker: AccessibilityPermissionChecking {
    public init() {}

    public func isAccessibilityTrusted() -> Bool {
        #if os(macOS)
            AXIsProcessTrusted()
        #else
            false
        #endif
    }

    public func requestAccessibility() {
        #if os(macOS)
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        #endif
    }
}

public struct SystemInputSessionSecurityChecker: InputSessionSecurityChecking {
    public init() {}

    public func isScreenLocked() -> Bool {
        #if os(macOS)
            guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any] else {
                return true
            }
            return (dictionary["CGSSessionScreenIsLocked"] as? Bool) ?? false
        #else
            true
        #endif
    }

    public func isSecureEventInputEnabled() -> Bool {
        #if os(macOS)
            IsSecureEventInputEnabled()
        #else
            false
        #endif
    }
}

public struct SystemScreenRecordingPermissionChecker: ScreenRecordingPermissionChecking {
    public init() {}

    public func isScreenRecordingGranted() -> Bool {
        #if os(macOS)
            CGPreflightScreenCaptureAccess()
        #else
            false
        #endif
    }

    public func requestScreenRecording() {
        #if os(macOS)
            _ = CGRequestScreenCaptureAccess()
        #endif
    }
}

public struct DisplayBounds: Equatable, Sendable {
    public static let defaultBounds = Self(originX: 0, originY: 0, width: 1920, height: 1080)

    public let originX: Double
    public let originY: Double
    public let width: Double
    public let height: Double

    public init(originX: Double, originY: Double, width: Double, height: Double) {
        self.originX = originX.isFinite ? originX : 0
        self.originY = originY.isFinite ? originY : 0
        self.width = width.isFinite && width > 0 ? width : 1
        self.height = height.isFinite && height > 0 ? height : 1
    }

    public func point(normalizedX: Float, normalizedY: Float) -> (x: Double, y: Double) {
        let clampedX = normalizedX.isFinite ? min(1, max(0, Double(normalizedX))) : 0
        let clampedY = normalizedY.isFinite ? min(1, max(0, Double(normalizedY))) : 0
        return (originX + clampedX * width, originY + clampedY * height)
    }

    #if os(macOS)
        public static func resolveForDisplay(_ displayID: UInt32) -> Self? {
            let rect = CGDisplayBounds(displayID)
            guard rect.width > 0, rect.height > 0 else {
                return nil
            }
            return Self(
                originX: Double(rect.origin.x),
                originY: Double(rect.origin.y),
                width: Double(rect.size.width),
                height: Double(rect.size.height)
            )
        }

        public static func forDisplay(_ displayID: UInt32) -> Self {
            resolveForDisplay(displayID) ?? defaultBounds
        }
    #endif
}
