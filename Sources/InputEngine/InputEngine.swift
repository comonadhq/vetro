import CoreProtocol
import Foundation

public actor InputEngine {
    let injector: any HIDEventInjector
    let permissionChecker: any AccessibilityPermissionChecking
    let sessionSecurityChecker: any InputSessionSecurityChecking
    var tracker = HeldInputTracker()
    var pendingReleaseActions: [InjectedHIDAction] = []
    var hasUntoldLift = false
    var displayBounds: DisplayBounds
    var activeSessionID: UUID?
    var isSessionInputEnabled = true
    var surfaceState: InputSurfaceState = .unavailable
    var surfaceRevisionCounter = RevisionCounter()
    var liveWindowChecker: (any LiveWindowGeometryChecking)?
    let simulator: (any SimulatorFinding)?
    let enableNativeMagnifyEvents: Bool
    let clickTiming: ClickTiming
    var clickCounter = ClickCounter()
    let scrollPlaces: ScrollPlaces?
    var scrollGate = ScrollGate()
    var scrollQuestion: Task<Void, Never>?

    public internal(set) var injectedActionCount = 0
    public internal(set) var releaseInvocationCount = 0
    public internal(set) var lastReleaseReason: InputReleaseReason?
    public internal(set) var magnifyFallbackCount = 0
    public internal(set) var lastMagnifyFallbackReason: String?

    public init(
        injector: any HIDEventInjector,
        permissionChecker: any AccessibilityPermissionChecking = SystemAccessibilityPermissionChecker(),
        sessionSecurityChecker: any InputSessionSecurityChecking = SystemInputSessionSecurityChecker(),
        displayBounds: DisplayBounds = .defaultBounds,
        liveWindowChecker: (any LiveWindowGeometryChecking)? = nil,
        enableNativeMagnifyEvents: Bool = false,
        clickTiming: ClickTiming = .system,
        scrollPlaces: ScrollPlaces? = nil,
        simulator: (any SimulatorFinding)? = nil
    ) {
        self.injector = injector
        self.permissionChecker = permissionChecker
        self.sessionSecurityChecker = sessionSecurityChecker
        self.displayBounds = displayBounds
        self.liveWindowChecker = liveWindowChecker
        self.enableNativeMagnifyEvents = enableNativeMagnifyEvents
        self.clickTiming = clickTiming
        self.scrollPlaces = scrollPlaces
        self.simulator = simulator
    }

    #if os(macOS)
        public init(
            permissionChecker: any AccessibilityPermissionChecking = SystemAccessibilityPermissionChecker(),
            sessionSecurityChecker: any InputSessionSecurityChecking = SystemInputSessionSecurityChecker(),
            displayBounds: DisplayBounds = .defaultBounds,
            liveWindowChecker: (any LiveWindowGeometryChecking)? = nil,
            enableNativeMagnifyEvents: Bool = false
        ) {
            injector = CGEventInjector()
            self.permissionChecker = permissionChecker
            self.sessionSecurityChecker = sessionSecurityChecker
            self.displayBounds = displayBounds
            self.liveWindowChecker = liveWindowChecker
            self.enableNativeMagnifyEvents = enableNativeMagnifyEvents
            clickTiming = .system
            scrollPlaces = nil
            simulator = nil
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
            surfaceState = .unavailable
            surfaceRevisionCounter = RevisionCounter()
        } else {
            if activeSessionID == nil {
                surfaceState = .unavailable
                surfaceRevisionCounter = RevisionCounter()
            }
            if !pendingReleaseActions.isEmpty {
                _ = flushPendingReleasesIfTrusted()
            }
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
        surfaceState = .unavailable
        releaseAllInputs(reason: reason)
    }

    public func handleInput(
        _ event: InputEvent,
        sessionID: UUID? = nil,
        sessionPhase: SessionPhase
    ) throws(InputEngineError) {
        let secureInputActive = try validateManualInputGate(sessionID: sessionID, sessionPhase: sessionPhase)
        if case let .contentZoom(phase, magnificationDelta) = event {
            try injectContentZoom(
                phase: phase,
                magnificationDelta: Double(magnificationDelta),
                secureInputActive: secureInputActive
            )
            return
        }
        try inject(
            tracker.translate(event, bounds: displayBounds, layout: injector.keyLayout),
            secureInputActive: secureInputActive
        )
    }

    func inject(_ actions: [InjectedHIDAction], secureInputActive: Bool = false) throws(InputEngineError) {
        for action in actions {
            if case let .scroll(scroll) = action {
                try post(scroll)
            } else {
                try postSteps(scrollGate.passHeldSteps())
                try postAction(action, secureInputActive: secureInputActive)
            }
        }
    }

    func postAction(_ action: InjectedHIDAction, secureInputActive: Bool = false) throws(InputEngineError) {
        try injector.inject(clickCounter.counted(action, timing: clickTiming), secureInputActive: secureInputActive)
        injectedActionCount += 1
    }

    func injectContentZoom(
        phase: ContentZoomPhase,
        magnificationDelta: Double,
        secureInputActive: Bool = false
    ) throws(InputEngineError) {
        guard magnificationDelta.isFinite else {
            return
        }
        if enableNativeMagnifyEvents {
            do {
                try injector.inject(
                    .magnify(phase: phase, magnificationDelta: magnificationDelta),
                    secureInputActive: secureInputActive
                )
                injectedActionCount += 1
                if phase == .ended || phase == .cancelled {
                    tracker.resetContentZoomAccumulator()
                }
                return
            } catch {
                magnifyFallbackCount += 1
                lastMagnifyFallbackReason = String(describing: error)
            }
        }
        try inject(
            tracker.translateContentZoomKeySteps(
                phase: phase,
                magnificationDelta: magnificationDelta,
                layout: injector.keyLayout
            ),
            secureInputActive: secureInputActive
        )
    }

    public func releaseAllInputs(reason: InputReleaseReason) {
        let hasActionsToRelease = tracker.hasHeldInputs || !pendingReleaseActions.isEmpty
        let canDeliver = hasActionsToRelease && permissionChecker.isAccessibilityTrusted()
        enqueueAndDeliverReleases(reason: reason, canDeliverNow: canDeliver)
    }

    public func releaseHeldInputsIfNeeded(reason: InputReleaseReason) {
        guard hasHeldInputs else {
            return
        }
        releaseAllInputs(reason: reason)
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

    @discardableResult
    func validateManualInputGate(sessionID: UUID?, sessionPhase: SessionPhase) throws(InputEngineError) -> Bool {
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
        if sessionSecurityChecker.isScreenLocked() {
            releaseHeldInputsIfNeeded(reason: .screenLocked)
            throw .screenLocked
        }
        let secureInputActive = sessionSecurityChecker.isSecureEventInputEnabled()
        try deliverPendingReleasesOrThrow(secureInputActive: secureInputActive)
        return secureInputActive
    }

    func validateAutomatedInputGate(sessionID: UUID?, sessionPhase: SessionPhase) throws(InputEngineError) {
        let secureInputActive = try validateManualInputGate(sessionID: sessionID, sessionPhase: sessionPhase)
        if secureInputActive {
            releaseHeldInputsIfNeeded(reason: .secureEventInputActive)
            throw .secureEventInputActive
        }
    }

    public func takeUntoldLift() -> Bool {
        defer { hasUntoldLift = false }
        return hasUntoldLift
    }

    func liftHeldInputs() {
        if tracker.hasHeldInputs {
            hasUntoldLift = hasUntoldLift || tracker.hasPress
            releaseAllInputs(reason: .surfaceChanged)
        }
    }

    func enqueueAndDeliverReleases(reason: InputReleaseReason, canDeliverNow: Bool) {
        defer { injector.releaseVirtualInputs(closingVirtualKeyboard: reason != .biometricUnlock) }
        scrollGate.dropHeldSteps()
        let newlyReleased = tracker.releaseAllActions().flatMap(throughTheScrollGate)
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
    func deliverPendingReleases() -> Bool {
        do {
            try deliverPendingReleasesOrThrow()
            return true
        } catch {
            return false
        }
    }

    func deliverPendingReleasesOrThrow(secureInputActive: Bool? = nil) throws(InputEngineError) {
        guard !pendingReleaseActions.isEmpty else {
            return
        }
        let secureActive = secureInputActive ?? sessionSecurityChecker.isSecureEventInputEnabled()
        var index = 0
        while index < pendingReleaseActions.count {
            do {
                try injector.inject(pendingReleaseActions[index], secureInputActive: secureActive)
                index += 1
            } catch {
                pendingReleaseActions.removeFirst(index)
                throw error
            }
        }
        pendingReleaseActions.removeAll()
    }
}
