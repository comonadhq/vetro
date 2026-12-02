import CoreProtocol
import Foundation

public actor InputEngine {
    private let injector: any HIDEventInjector
    private let permissionChecker: any AccessibilityPermissionChecking
    private var tracker = HeldInputTracker()
    private var pendingReleaseActions: [InjectedHIDAction] = []
    private var displayBounds: DisplayBounds
    private var activeSessionID: UUID?
    private var isSessionInputEnabled = true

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
        tracker.hasHeldInputs || !pendingReleaseActions.isEmpty
    }

    public var hasPendingReleases: Bool {
        !pendingReleaseActions.isEmpty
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

    public func activateSession(_ sessionID: UUID, inputEnabled: Bool) {
        if let existing = activeSessionID, existing != sessionID {
            releaseAllInputs(reason: .disconnect)
        } else if !pendingReleaseActions.isEmpty {
            _ = flushPendingReleasesIfTrusted()
        }
        activeSessionID = sessionID
        isSessionInputEnabled = inputEnabled
    }

    public func setInputEnabled(
        _ enabled: Bool,
        forSession sessionID: UUID? = nil,
        releaseReason: InputReleaseReason = .viewOnlyEnabled
    ) {
        if let sessionID, activeSessionID != sessionID {
            return
        }
        isSessionInputEnabled = enabled
        if !enabled {
            releaseAllInputs(reason: releaseReason)
        }
    }

    public func endSession(_ sessionID: UUID? = nil, reason: InputReleaseReason) {
        if let sessionID, activeSessionID != sessionID {
            return
        }
        activeSessionID = nil
        isSessionInputEnabled = false
        releaseAllInputs(reason: reason)
    }

    public func handleInput(
        _ event: InputEvent,
        sessionID: UUID? = nil,
        sessionPhase: SessionPhase
    ) throws(InputEngineError) {
        if let sessionID {
            guard activeSessionID == sessionID else {
                throw .sessionInactive
            }
        }
        guard case let .active(_, inputEnabled, _) = sessionPhase else {
            throw .sessionInactive
        }
        guard inputEnabled, isSessionInputEnabled else {
            throw .protocolViolation(.inputDisabledByHost)
        }
        guard permissionChecker.isAccessibilityTrusted() else {
            isSessionInputEnabled = false
            enqueueAndDeliverReleases(reason: .permissionRevoked, canDeliverNow: false)
            throw .accessibilityPermissionMissing
        }
        try deliverPendingReleasesOrThrow()
        let actions = tracker.translate(event, bounds: displayBounds)
        for action in actions {
            try injector.inject(action)
            injectedActionCount += 1
        }
    }

    public func releaseAllInputs(reason: InputReleaseReason) {
        let hasActionsToRelease = tracker.hasHeldInputs || !pendingReleaseActions.isEmpty
        let canDeliver = hasActionsToRelease && permissionChecker.isAccessibilityTrusted()
        enqueueAndDeliverReleases(reason: reason, canDeliverNow: canDeliver)
    }

    @discardableResult
    public func flushPendingReleasesIfTrusted() -> Bool {
        guard !pendingReleaseActions.isEmpty else {
            return true
        }
        guard permissionChecker.isAccessibilityTrusted() else {
            return false
        }
        return deliverPendingReleases()
    }

    private func enqueueAndDeliverReleases(reason: InputReleaseReason, canDeliverNow: Bool) {
        let newlyReleased = tracker.releaseAllActions()
        if !newlyReleased.isEmpty {
            pendingReleaseActions.append(contentsOf: newlyReleased)
        }
        releaseInvocationCount += 1
        lastReleaseReason = reason
        if canDeliverNow {
            _ = deliverPendingReleases()
        }
    }

    @discardableResult
    private func deliverPendingReleases() -> Bool {
        do {
            try deliverPendingReleasesOrThrow()
            return true
        } catch {
            return false
        }
    }

    private func deliverPendingReleasesOrThrow() throws(InputEngineError) {
        var index = 0
        while index < pendingReleaseActions.count {
            do {
                try injector.inject(pendingReleaseActions[index])
                index += 1
            } catch {
                pendingReleaseActions.removeFirst(index)
                throw error
            }
        }
        pendingReleaseActions.removeAll()
    }
}
