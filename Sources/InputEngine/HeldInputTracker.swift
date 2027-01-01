import CoreProtocol
import Foundation

public struct HeldInputTracker: Equatable, Sendable {
    public static let contentZoomStepThreshold: Double = 0.12
    public static let zoomInScancode: UInt16 = 0x18
    public static let zoomOutScancode: UInt16 = 0x1B
    private static let deleteScancode: UInt16 = 0x33
    private static let maxZoomStepsPerEvent = 4

    public internal(set) var activeModifiers: KeyModifiers = []
    public internal(set) var heldMouseButtons: Set<MouseButton> = []
    public internal(set) var lastPointerX: Double = 0
    public internal(set) var lastPointerY: Double = 0
    var fingerGesture = FingerGesture.none
    var heldPen = HeldPen.away
    var gamepad = GamepadState.neutral
    var heldPositions: Set<UInt16> = []
    var heldLabels: [UInt16: UInt16] = [:]
    private var pendingContentZoomDelta: Double = 0
    private var scroll = OpenScroll()
    private var scrollSum = ScrollSum()

    var lastPointer: GlobalPointerPoint {
        GlobalPointerPoint(x: lastPointerX, y: lastPointerY)
    }

    public init() {}

    public var heldKeys: Set<UInt16> {
        heldPositions.union(heldLabels.values)
    }

    public var hasHeldInputs: Bool {
        hasPress || scroll.isOpen
    }

    var hasPress: Bool {
        !heldKeys.isEmpty || !heldMouseButtons.isEmpty || !activeModifiers.isEmpty
            || fingerGesture != .none || heldPen != .away || gamepad != .neutral
    }

    public mutating func translate(
        _ event: InputEvent,
        bounds: DisplayBounds,
        layout: MacKeyLayout = MacKeyLayout()
    ) -> [InjectedHIDAction] {
        switch event {
        case let .pointerMove(normalizedX, normalizedY):
            let coords = bounds.point(normalizedX: normalizedX, normalizedY: normalizedY)
            return translatePointerMove(x: coords.x, y: coords.y)
        case let .pointerButton(button, isDown, normalizedX, normalizedY):
            let coords = bounds.point(normalizedX: normalizedX, normalizedY: normalizedY)
            return translatePointerButton(button: button, isDown: isDown, x: coords.x, y: coords.y)
        case .scroll, .key, .dictatedText, .typedText, .systemAction, .contentZoom, .device:
            return translateNonPointer(event, layout: layout)
        }
    }

    public mutating func translate(
        _ event: InputEvent,
        mappedPoint: GlobalPointerPoint?,
        layout: MacKeyLayout = MacKeyLayout()
    ) -> [InjectedHIDAction] {
        switch event {
        case .pointerMove:
            guard let mappedPoint else { return [] }
            return translatePointerMove(x: mappedPoint.x, y: mappedPoint.y)
        case let .pointerButton(button, isDown, _, _):
            guard let mappedPoint else { return [] }
            return translatePointerButton(button: button, isDown: isDown, x: mappedPoint.x, y: mappedPoint.y)
        case let .scroll(deltaX, deltaY, isPrecise, phase):
            guard scroll.accepts(phase) else {
                return []
            }
            let step = scrollSum.wholeStep(deltaX: deltaX, deltaY: deltaY, phase: phase)
            return [.scroll(ScrollInjection(
                deltaX: step.x, deltaY: step.y, isPrecise: isPrecise, location: mappedPoint, phase: phase
            ))]
        case .key, .dictatedText, .typedText, .systemAction, .contentZoom, .device:
            return translateNonPointer(event, layout: layout)
        }
    }

    var isPointerTaken: Bool {
        if case .mirrored = fingerGesture { true } else { heldPen.isDown }
    }

    private mutating func translatePointerMove(x: Double, y: Double) -> [InjectedHIDAction] {
        guard !isPointerTaken else {
            return []
        }
        lastPointerX = x
        lastPointerY = y
        if let dragButton = primaryHeldMouseButton {
            return [.mouseDragged(button: dragButton, x: x, y: y, modifiers: activeModifiers)]
        }
        return [.mouseMove(x: x, y: y, modifiers: activeModifiers)]
    }

    mutating func translatePointerButton(
        button: MouseButton,
        isDown: Bool,
        x: Double,
        y: Double
    ) -> [InjectedHIDAction] {
        guard !isPointerTaken else {
            return []
        }
        lastPointerX = x
        lastPointerY = y
        if isDown {
            heldMouseButtons.insert(button)
        } else if heldMouseButtons.remove(button) == nil {
            return []
        }
        return [.mouseButton(button: button, isDown: isDown, x: x, y: y, modifiers: activeModifiers)]
    }

    private mutating func translateNonPointer(_ event: InputEvent, layout: MacKeyLayout) -> [InjectedHIDAction] {
        switch event {
        case .scroll:
            return translate(event, mappedPoint: nil)
        case let .key(scancode, isDown, modifiers, names):
            activeModifiers = modifiers.union(modifiersOfTheFingers)
            return translateKey(scancode, isDown: isDown, names: names, on: layout)
        case let .dictatedText(rawText):
            let sanitized = Self.stripLineBreaks(rawText)
            return sanitized.isEmpty ? [] : [.unicodeText(sanitized)]
        case let .typedText(rawText, deleteCount):
            return Self.typing(TypedText.clean(rawText), deleting: Int(deleteCount))
        case .systemAction(.showApps):
            return [.openAppsView]
        case let .systemAction(action):
            if let mediaKeyType = SystemMediaKeyTable.mediaKeyType(for: action) {
                return [
                    .systemDefinedKey(keyType: mediaKeyType, isDown: true),
                    .systemDefinedKey(keyType: mediaKeyType, isDown: false)
                ]
            }
            guard let shortcut = SystemShortcutTable.systemShortcut(for: action) else {
                return []
            }
            var actions: [InjectedHIDAction] = [
                .key(scancode: shortcut.scancode, isDown: true, modifiers: shortcut.modifiers),
                .key(scancode: shortcut.scancode, isDown: false, modifiers: shortcut.modifiers)
            ]
            if !shortcut.modifiers.isEmpty {
                actions.append(.modifierFlags([]))
            }
            return actions
        case let .contentZoom(phase, magnificationDelta):
            return translateContentZoomKeySteps(
                phase: phase,
                magnificationDelta: Double(magnificationDelta),
                layout: layout
            )
        case .pointerMove, .pointerButton, .device:
            return []
        }
    }

    private static func typing(_ text: String, deleting count: Int) -> [InjectedHIDAction] {
        let deletes = (0 ..< count).flatMap { _ in
            [true, false].map { InjectedHIDAction.key(scancode: deleteScancode, isDown: $0, modifiers: []) }
        }
        return deletes + (text.isEmpty ? [] : [.unicodeText(text)])
    }

    public mutating func resetContentZoomAccumulator() {
        pendingContentZoomDelta = 0
    }

    public mutating func translateContentZoomKeySteps(
        phase: ContentZoomPhase,
        magnificationDelta: Double,
        layout: MacKeyLayout = MacKeyLayout()
    ) -> [InjectedHIDAction] {
        guard magnificationDelta.isFinite else {
            return []
        }
        switch phase {
        case .began:
            pendingContentZoomDelta = magnificationDelta
        case .changed, .ended:
            pendingContentZoomDelta += magnificationDelta
        case .cancelled:
            pendingContentZoomDelta = 0
            return []
        }

        let magnitude = abs(pendingContentZoomDelta)
        var actions: [InjectedHIDAction] = []
        if magnitude >= Self.contentZoomStepThreshold {
            let isZoomIn = pendingContentZoomDelta > 0
            let press = layout.zoomPress(isIn: isZoomIn)
            let rawStepsFloat = (magnitude / Self.contentZoomStepThreshold).rounded(.towardZero)
            let maxStepsFloat = Double(Self.maxZoomStepsPerEvent)
            let steps: Int
            if !rawStepsFloat.isFinite || rawStepsFloat > maxStepsFloat {
                steps = Self.maxZoomStepsPerEvent
                pendingContentZoomDelta = 0
            } else {
                steps = Int(rawStepsFloat)
                let consumed = Double(steps) * Self.contentZoomStepThreshold
                pendingContentZoomDelta += isZoomIn ? -consumed : consumed
            }
            for _ in 0 ..< steps where !heldKeys.contains(press.scancode) {
                actions.append(.key(scancode: press.scancode, isDown: true, modifiers: press.modifiers))
                actions.append(.key(scancode: press.scancode, isDown: false, modifiers: press.modifiers))
            }
            if !actions.isEmpty {
                actions.append(.modifierFlags(activeModifiers))
            }
        }
        if phase == .ended {
            pendingContentZoomDelta = 0
        }
        return actions
    }

    public mutating func releaseAllActions() -> [InjectedHIDAction] {
        var actions = releasePen() + releaseGamepad() + liftMouseButtons()
        for scancode in heldKeys.sorted() {
            actions.append(.key(scancode: scancode, isDown: false, modifiers: []))
        }
        if !activeModifiers.isEmpty {
            actions.append(.modifierFlags([]))
        }
        if let end = scroll.close() {
            actions.append(.scroll(ScrollInjection(deltaX: 0, deltaY: 0, isPrecise: true, phase: end)))
        }
        heldPositions.removeAll()
        heldLabels.removeAll()
        activeModifiers = []
        fingerGesture = .none
        pendingContentZoomDelta = 0
        return actions
    }

    mutating func liftMouseButtons() -> [InjectedHIDAction] {
        defer { heldMouseButtons.removeAll() }
        return heldMouseButtons.sorted { $0.rawValue < $1.rawValue }.map { button in
            .mouseButton(button: button, isDown: false, x: lastPointerX, y: lastPointerY)
        }
    }

    public static func stripLineBreaks(_ text: String) -> String {
        DictationChunker.stripLineBreaks(text)
    }

    var primaryHeldMouseButton: MouseButton? {
        MouseButton.allCases.first(where: heldMouseButtons.contains)
    }
}
