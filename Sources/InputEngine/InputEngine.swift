import CoreProtocol
import Foundation

public actor InputEngine {
    private let injector: any HIDEventInjector
    private let permissionChecker: any AccessibilityPermissionChecking
    private var tracker = HeldInputTracker()
    private var displayBounds: DisplayBounds

    public private(set) var injectedActionCount = 0
    public private(set) var releaseInvocationCount = 0
    public private(set) var lastReleaseReason: InputReleaseReason?

    public init(
        injector: any HIDEventInjector,
        permissionChecker: any AccessibilityPermissionChecking = SystemAccessibilityPermissionChecker(),
        displayBounds: DisplayBounds = .defaultBounds
    ) {
        self.injector = injector
        self.permissionChecker = permissionChecker
        self.displayBounds = displayBounds
    }

    #if os(macOS)
        public init(
            permissionChecker: any AccessibilityPermissionChecking = SystemAccessibilityPermissionChecker(),
            displayBounds: DisplayBounds = .defaultBounds
        ) {
            injector = CGEventInjector()
            self.permissionChecker = permissionChecker
            self.displayBounds = displayBounds
        }
    #endif

    public var hasHeldInputs: Bool {
        tracker.hasHeldInputs
    }

    public var heldKeyCount: Int {
        tracker.heldKeys.count
    }

    public var heldMouseButtonCount: Int {
        tracker.heldMouseButtons.count
    }

    public var activeModifiers: KeyModifiers {
        tracker.activeModifiers
    }

    public func updateDisplayBounds(_ bounds: DisplayBounds) {
        displayBounds = bounds
    }

    public func handleInput(_ event: InputEvent, sessionPhase: SessionPhase) throws(InputEngineError) {
        guard case let .active(_, inputEnabled, _) = sessionPhase else {
            throw .sessionInactive
        }
        guard inputEnabled else {
            throw .protocolViolation(.inputDisabledByHost)
        }
        guard permissionChecker.isAccessibilityTrusted() else {
            releaseAllInputs(reason: .permissionRevoked)
            throw .accessibilityPermissionMissing
        }
        let actions = tracker.translate(event, bounds: displayBounds)
        for action in actions {
            try injector.inject(action)
            injectedActionCount += 1
        }
    }

    public func releaseAllInputs(reason: InputReleaseReason) {
        let actions = tracker.releaseAllActions()
        releaseInvocationCount += 1
        lastReleaseReason = reason
        for action in actions {
            try? injector.inject(action)
        }
    }
}
