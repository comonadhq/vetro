import CoreProtocol
import Foundation

public struct ScrollInjection: Equatable, Sendable {
    public let deltaX: Double
    public let deltaY: Double
    public let isPrecise: Bool
    public let location: GlobalPointerPoint?
    public let phase: ScrollGesturePhase

    public init(
        deltaX: Double,
        deltaY: Double,
        isPrecise: Bool,
        location: GlobalPointerPoint? = nil,
        phase: ScrollGesturePhase = .none
    ) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.isPrecise = isPrecise
        self.location = location
        self.phase = phase
    }
}

public struct MouseButtonInjection: Equatable, Sendable {
    public let button: MouseButton
    public let isDown: Bool
    public let x: Double
    public let y: Double
    public let modifiers: KeyModifiers
    public let clickCount: Int

    public init(
        button: MouseButton,
        isDown: Bool,
        x: Double,
        y: Double,
        modifiers: KeyModifiers = [],
        clickCount: Int = 1
    ) {
        self.button = button
        self.isDown = isDown
        self.x = x
        self.y = y
        self.modifiers = modifiers
        self.clickCount = clickCount
    }
}

public enum InjectedHIDAction: Equatable, Sendable {
    case mouseMove(x: Double, y: Double, modifiers: KeyModifiers = [])
    case mouseDragged(button: MouseButton, x: Double, y: Double, modifiers: KeyModifiers = [])
    case mouseButton(MouseButtonInjection)
    case scroll(ScrollInjection)
    case key(scancode: UInt16, isDown: Bool, modifiers: KeyModifiers)
    case modifierFlags(KeyModifiers)
    case unicodeText(String)
    case openAppsView
    case systemDefinedKey(keyType: Int32, isDown: Bool)
    case magnify(phase: ContentZoomPhase, magnificationDelta: Double)
    case pen(PenAction, modifiers: KeyModifiers)
    case game(GameAction)

    public static func mouseButton(
        button: MouseButton,
        isDown: Bool,
        x: Double,
        y: Double,
        modifiers: KeyModifiers = [],
        clickCount: Int = 1
    ) -> Self {
        .mouseButton(
            MouseButtonInjection(
                button: button,
                isDown: isDown,
                x: x,
                y: y,
                modifiers: modifiers,
                clickCount: clickCount
            )
        )
    }
}

public protocol HIDEventInjector: Sendable {
    func inject(_ action: InjectedHIDAction) throws(InputEngineError)
    func disconnectGamepad()
}

public extension HIDEventInjector {
    func disconnectGamepad() {}
}

#if os(macOS)
    import AppKit
    import CoreGraphics

    public struct CGEventInjector: HIDEventInjector {
        private static let appsApplicationURL = URL(fileURLWithPath: "/System/Applications/Apps.app")

        let gamepad: (any VirtualGamepadPort)?
        let virtualMouse: (any VirtualMousePort)?
        let postTurnCGEvent: @Sendable (CGEvent) -> Void

        public init(
            gamepad: (any VirtualGamepadPort)? = nil,
            virtualMouse: (any VirtualMousePort)? = nil
        ) {
            self.gamepad = gamepad
            self.virtualMouse = virtualMouse
            postTurnCGEvent = { $0.post(tap: .cghidEventTap) }
        }

        public func disconnectGamepad() {
            gamepad?.close()
            virtualMouse?.close()
        }

        public func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
            switch action {
            case let .mouseMove(x, y, modifiers):
                try postMouseEvent(
                    source: requireEventSource(),
                    type: .mouseMoved,
                    button: .left,
                    point: GlobalPointerPoint(x: x, y: y),
                    modifiers: modifiers
                )
            case let .mouseDragged(button, x, y, modifiers):
                try postMouseEvent(
                    source: requireEventSource(),
                    type: Self.dragEventType(for: button),
                    button: button,
                    point: GlobalPointerPoint(x: x, y: y),
                    modifiers: modifiers
                )
            case let .mouseButton(click):
                let eventType = Self.buttonEventType(for: click.button, isDown: click.isDown)
                try postMouseEvent(
                    source: requireEventSource(),
                    type: eventType,
                    button: click.button,
                    point: GlobalPointerPoint(x: click.x, y: click.y),
                    modifiers: click.modifiers,
                    clickCount: click.clickCount
                )
            case let .scroll(scroll):
                try postScrollEvent(source: requireEventSource(), scroll: scroll)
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
                try postUnicodeText(text: text)
            case .openAppsView:
                try openAppsView()
            case let .systemDefinedKey(keyType, isDown):
                try postSystemDefinedKey(keyType: keyType, isDown: isDown)
            case let .magnify(phase, magnificationDelta):
                try postMagnifyEvent(
                    source: requireEventSource(),
                    phase: phase,
                    magnificationDelta: magnificationDelta
                )
            case let .pen(action, modifiers):
                try postPen(action, modifiers: modifiers)
            case let .game(action):
                try postGame(action)
            }
        }

        func requireEventSource() throws(InputEngineError) -> CGEventSource {
            guard let source = CGEventSource(stateID: .hidSystemState) else {
                throw .eventCreationFailed("CGEventSource unavailable")
            }
            return source
        }

        private func openAppsView() throws(InputEngineError) {
            guard NSWorkspace.shared.open(Self.appsApplicationURL) else {
                throw .eventCreationFailed("failed to open Apps view")
            }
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

        public static func isModifierScancode(_ scancode: UInt16) -> Bool {
            switch scancode {
            case 0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E:
                true
            default:
                false
            }
        }

        public static func makeMouseEvent(
            source: CGEventSource?,
            type: CGEventType,
            button: MouseButton,
            point: GlobalPointerPoint,
            modifiers: KeyModifiers = [],
            clickCount: Int? = nil
        ) -> CGEvent? {
            guard let event = CGEvent(
                mouseEventSource: source,
                mouseType: type,
                mouseCursorPosition: CGPoint(x: point.x, y: point.y),
                mouseButton: cgMouseButton(for: button)
            ) else {
                return nil
            }
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button.rawValue))
            let flags = modifiers.isEmpty ? event.flags : Self.cgEventFlags(for: modifiers)
            event.flags = flags.union(.maskNonCoalesced)
            if let clickCount {
                event.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
            }
            return event
        }

        private func postMouseEvent(
            source: CGEventSource,
            type: CGEventType,
            button: MouseButton,
            point: GlobalPointerPoint,
            modifiers: KeyModifiers,
            clickCount: Int? = nil
        ) throws(InputEngineError) {
            guard let event = Self.makeMouseEvent(
                source: source,
                type: type,
                button: button,
                point: point,
                modifiers: modifiers,
                clickCount: clickCount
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

        private func postScrollEvent(
            source: CGEventSource,
            scroll: ScrollInjection
        ) throws(InputEngineError) {
            guard let event = Self.makeScrollEvent(
                source: source,
                deltaX: scroll.deltaX,
                deltaY: scroll.deltaY,
                isPrecise: scroll.isPrecise,
                location: scroll.location,
                phase: scroll.phase
            ) else {
                throw .eventCreationFailed("failed to construct scroll CGEvent")
            }
            event.post(tap: .cghidEventTap)
        }

        private static let intrinsicKeyFlags: CGEventFlags = [
            .maskSecondaryFn,
            .maskNumericPad,
            .maskNonCoalesced
        ]

        public static func makeKeyEvent(
            source: CGEventSource?,
            scancode: UInt16,
            isDown: Bool,
            modifiers: KeyModifiers
        ) -> CGEvent? {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: scancode, keyDown: isDown),
                  let ownFlags = Self.ownFlags(ofKey: scancode, isDown: isDown)
            else {
                return nil
            }
            if Self.isModifierScancode(scancode) {
                event.type = .flagsChanged
            }
            event.flags = Self.keyEventFlags(
                ownFlags: ownFlags.intersection(Self.intrinsicKeyFlags),
                keyboardFlags: event.flags,
                modifiers: modifiers
            )
            return event
        }

        private func postKeyEvent(
            source: CGEventSource,
            scancode: UInt16,
            isDown: Bool,
            modifiers: KeyModifiers
        ) throws(InputEngineError) {
            guard let event = Self.makeKeyEvent(
                source: source,
                scancode: scancode,
                isDown: isDown,
                modifiers: modifiers
            ) else {
                throw .eventCreationFailed("failed to construct keyboard CGEvent")
            }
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

        public static func utf16EventChunks(for text: String, maxUnits: Int = 20) -> [[UniChar]] {
            TypedText.pieces(of: text, limit: maxUnits) { $0.utf16.count }.map { Array($0.utf16) }
        }

        public static func makeIsolatedUnicodeEvents(
            for text: String
        ) throws(InputEngineError) -> [(keyDown: CGEvent, keyUp: CGEvent)] {
            guard let source = CGEventSource(stateID: .privateState) else {
                throw .eventCreationFailed("CGEventSource unavailable")
            }
            var pairs: [(keyDown: CGEvent, keyUp: CGEvent)] = []
            for var slice in Self.utf16EventChunks(for: text) {
                guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
                else {
                    throw .eventCreationFailed("failed to construct unicode CGEvent")
                }
                keyDown.flags = []
                keyUp.flags = []
                keyDown.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                keyUp.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                pairs.append((keyDown: keyDown, keyUp: keyUp))
            }
            return pairs
        }

        private func postUnicodeText(text: String) throws(InputEngineError) {
            for pair in try Self.makeIsolatedUnicodeEvents(for: text) {
                pair.keyDown.post(tap: .cghidEventTap)
                pair.keyUp.post(tap: .cghidEventTap)
            }
        }
    }

    public extension CGEventInjector {
        static func cgScrollPhase(for phase: ScrollPhase) -> Int64 {
            switch phase {
            case .began:
                Int64(CGScrollPhase.began.rawValue)
            case .changed:
                Int64(CGScrollPhase.changed.rawValue)
            case .ended:
                Int64(CGScrollPhase.ended.rawValue)
            case .cancelled:
                Int64(CGScrollPhase.cancelled.rawValue)
            case .mayBegin:
                Int64(CGScrollPhase.mayBegin.rawValue)
            }
        }

        static func cgMomentumPhase(for phase: ScrollMomentumPhase) -> Int64 {
            switch phase {
            case .began:
                Int64(CGMomentumScrollPhase.begin.rawValue)
            case .changed:
                Int64(CGMomentumScrollPhase.continuous.rawValue)
            case .ended:
                Int64(CGMomentumScrollPhase.end.rawValue)
            }
        }

        static func makeScrollEvent(
            source: CGEventSource?,
            deltaX: Double,
            deltaY: Double,
            isPrecise: Bool,
            location: GlobalPointerPoint?,
            phase: ScrollGesturePhase = .none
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
            switch phase {
            case .none:
                event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
                event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
            case let .active(activePhase):
                event.setIntegerValueField(.scrollWheelEventScrollPhase, value: cgScrollPhase(for: activePhase))
                event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
            case let .momentum(momentumPhase):
                event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
                event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: cgMomentumPhase(for: momentumPhase))
            }
            return event
        }
    }

    extension CGEventInjector {
        private static func cgMouseButton(for button: MouseButton) -> CGMouseButton {
            switch button {
            case .left:
                .left
            case .right:
                .right
            case .middle, .back, .forward:
                .center
            }
        }

        static func dragEventType(for button: MouseButton) -> CGEventType {
            switch button {
            case .left:
                .leftMouseDragged
            case .right:
                .rightMouseDragged
            case .middle, .back, .forward:
                .otherMouseDragged
            }
        }

        static func buttonEventType(for button: MouseButton, isDown: Bool) -> CGEventType {
            switch (button, isDown) {
            case (.left, true):
                .leftMouseDown
            case (.left, false):
                .leftMouseUp
            case (.right, true):
                .rightMouseDown
            case (.right, false):
                .rightMouseUp
            case (.middle, true), (.back, true), (.forward, true):
                .otherMouseDown
            case (.middle, false), (.back, false), (.forward, false):
                .otherMouseUp
            }
        }
    }
#endif
