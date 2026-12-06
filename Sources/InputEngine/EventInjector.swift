import CoreProtocol
import Foundation

public enum InjectedHIDAction: Equatable, Sendable {
    case mouseMove(x: Double, y: Double)
    case mouseDragged(button: MouseButton, x: Double, y: Double)
    case mouseButton(button: MouseButton, isDown: Bool, x: Double, y: Double)
    case scroll(deltaX: Double, deltaY: Double, isPrecise: Bool, location: GlobalPointerPoint? = nil)
    case key(scancode: UInt16, isDown: Bool, modifiers: KeyModifiers)
    case modifierFlags(KeyModifiers)
    case unicodeText(String)
    case openAppsView
}

public protocol HIDEventInjector: Sendable {
    func inject(_ action: InjectedHIDAction) throws(InputEngineError)
}

#if os(macOS)
    import AppKit
    import CoreGraphics

    public struct CGEventInjector: HIDEventInjector {
        private static let appsLauncherBundleIdentifier = "com.apple.apps.launcher"
        private static let appsApplicationURL = URL(fileURLWithPath: "/System/Applications/Apps.app")

        public init() {}

        public func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
            switch action {
            case let .mouseMove(x, y):
                try postMouseEvent(source: requireEventSource(), type: .mouseMoved, button: .left, x: x, y: y)
            case let .mouseDragged(button, x, y):
                try postMouseEvent(
                    source: requireEventSource(),
                    type: Self.dragEventType(for: button),
                    button: button,
                    x: x,
                    y: y
                )
            case let .mouseButton(button, isDown, x, y):
                let eventType = Self.buttonEventType(for: button, isDown: isDown)
                try postMouseEvent(source: requireEventSource(), type: eventType, button: button, x: x, y: y)
            case let .scroll(deltaX, deltaY, isPrecise, location):
                try postScrollEvent(
                    source: requireEventSource(),
                    deltaX: deltaX,
                    deltaY: deltaY,
                    isPrecise: isPrecise,
                    location: location
                )
            case let .key(scancode, isDown, modifiers):
                try postKeyEvent(
                    source: requireEventSource(),
                    scancode: scancode,
                    isDown: isDown,
                    modifiers: modifiers
                )
            case let .modifierFlags(modifiers):
                try postFlagsChanged(source: requireEventSource(), modifiers: modifiers)
            case let .unicodeText(text):
                try postUnicodeText(source: requireEventSource(), text: text)
            case .openAppsView:
                try openAppsView()
            }
        }

        private func requireEventSource() throws(InputEngineError) -> CGEventSource {
            guard let source = CGEventSource(stateID: .hidSystemState) else {
                throw .eventCreationFailed("CGEventSource unavailable")
            }
            return source
        }

        private func openAppsView() throws(InputEngineError) {
            let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.appsLauncherBundleIdentifier)
                ?? Self.appsApplicationURL
            guard FileManager.default.fileExists(atPath: appURL.path) else {
                throw .eventCreationFailed("Apps launcher unavailable")
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: configuration, completionHandler: nil)
        }

        public static func cgEventFlags(for modifiers: KeyModifiers) -> CGEventFlags {
            var flags: CGEventFlags = []
            if modifiers.contains(.shift) {
                flags.insert(.maskShift)
            }
            if modifiers.contains(.control) {
                flags.insert(.maskControl)
            }
            if modifiers.contains(.option) {
                flags.insert(.maskAlternate)
            }
            if modifiers.contains(.command) {
                flags.insert(.maskCommand)
            }
            if modifiers.contains(.capsLock) {
                flags.insert(.maskAlphaShift)
            }
            return flags
        }

        private func postMouseEvent(
            source: CGEventSource,
            type: CGEventType,
            button: MouseButton,
            x: Double,
            y: Double
        ) throws(InputEngineError) {
            let point = CGPoint(x: x, y: y)
            guard let event = CGEvent(
                mouseEventSource: source,
                mouseType: type,
                mouseCursorPosition: point,
                mouseButton: Self.cgMouseButton(for: button)
            ) else {
                throw .eventCreationFailed("failed to construct mouse CGEvent")
            }
            event.post(tap: .cghidEventTap)
        }

        public static func clampedScrollWheelDelta(_ delta: Double) -> Int32 {
            guard delta.isFinite else {
                return 0
            }
            let rounded = delta.rounded()
            if rounded >= Double(Int32.max) {
                return Int32.max
            }
            if rounded <= Double(Int32.min) {
                return Int32.min
            }
            return Int32(rounded)
        }

        public static func makeScrollEvent(
            source: CGEventSource?,
            deltaX: Double,
            deltaY: Double,
            isPrecise: Bool,
            location: GlobalPointerPoint?
        ) -> CGEvent? {
            let units: CGScrollEventUnit = isPrecise ? .pixel : .line
            let wheel1 = Self.clampedScrollWheelDelta(deltaY)
            let wheel2 = Self.clampedScrollWheelDelta(deltaX)
            guard let event = CGEvent(
                scrollWheelEvent2Source: source,
                units: units,
                wheelCount: 2,
                wheel1: wheel1,
                wheel2: wheel2,
                wheel3: 0
            ) else {
                return nil
            }
            if let location {
                event.location = CGPoint(x: location.x, y: location.y)
            }
            return event
        }

        private func postScrollEvent(
            source: CGEventSource,
            deltaX: Double,
            deltaY: Double,
            isPrecise: Bool,
            location: GlobalPointerPoint?
        ) throws(InputEngineError) {
            guard let event = Self.makeScrollEvent(
                source: source,
                deltaX: deltaX,
                deltaY: deltaY,
                isPrecise: isPrecise,
                location: location
            ) else {
                throw .eventCreationFailed("failed to construct scroll CGEvent")
            }
            event.post(tap: .cghidEventTap)
        }

        private func postKeyEvent(
            source: CGEventSource,
            scancode: UInt16,
            isDown: Bool,
            modifiers: KeyModifiers
        ) throws(InputEngineError) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: scancode, keyDown: isDown) else {
                throw .eventCreationFailed("failed to construct keyboard CGEvent")
            }
            event.flags = Self.cgEventFlags(for: modifiers)
            event.post(tap: .cghidEventTap)
        }

        private func postFlagsChanged(source: CGEventSource, modifiers: KeyModifiers) throws(InputEngineError) {
            guard let event = CGEvent(source: source) else {
                throw .eventCreationFailed("failed to construct flagsChanged CGEvent")
            }
            event.type = .flagsChanged
            event.flags = Self.cgEventFlags(for: modifiers)
            event.post(tap: .cghidEventTap)
        }

        private func postUnicodeText(source: CGEventSource, text: String) throws(InputEngineError) {
            let utf16Units = Array(text.utf16)
            let chunkSize = 20
            var index = 0
            while index < utf16Units.count {
                let end = min(index + chunkSize, utf16Units.count)
                var slice = Array(utf16Units[index ..< end])
                guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
                else {
                    throw .eventCreationFailed("failed to construct unicode CGEvent")
                }
                keyDown.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                keyUp.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                keyDown.post(tap: .cghidEventTap)
                keyUp.post(tap: .cghidEventTap)
                index = end
            }
        }

        private static func cgMouseButton(for button: MouseButton) -> CGMouseButton {
            switch button {
            case .left:
                .left
            case .right:
                .right
            case .middle:
                .center
            }
        }

        private static func dragEventType(for button: MouseButton) -> CGEventType {
            switch button {
            case .left:
                .leftMouseDragged
            case .right:
                .rightMouseDragged
            case .middle:
                .otherMouseDragged
            }
        }

        private static func buttonEventType(for button: MouseButton, isDown: Bool) -> CGEventType {
            switch (button, isDown) {
            case (.left, true):
                .leftMouseDown
            case (.left, false):
                .leftMouseUp
            case (.right, true):
                .rightMouseDown
            case (.right, false):
                .rightMouseUp
            case (.middle, true):
                .otherMouseDown
            case (.middle, false):
                .otherMouseUp
            }
        }
    }
#endif
