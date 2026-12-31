import ApplicationServices
import CoreProtocol
import Foundation

enum FocusedAXToken: Equatable, @unchecked Sendable {
    case element(AXUIElement)
    case synthetic(String)

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.element(left), .element(right)):
            CFEqual(left, right)
        case let (.synthetic(left), .synthetic(right)):
            left == right
        default:
            false
        }
    }
}

struct FocusedPasswordRecipient: Equatable, Sendable {
    let processID: Int32
    let window: FocusedAXToken?
    let field: FocusedAXToken?

    init(
        processID: Int32,
        window: FocusedAXToken? = nil,
        field: FocusedAXToken? = nil
    ) {
        self.processID = processID
        self.window = window
        self.field = field
    }

    var hasVerifiedIdentity: Bool {
        processID > 0 && (window != nil || field != nil)
    }

    func matches(_ other: Self) -> Bool {
        hasVerifiedIdentity
            && other.hasVerifiedIdentity
            && processID == other.processID
            && window == other.window
            && field == other.field
    }
}

enum SystemFocusedPasswordRecipientReader {
    private static let axTimeoutSeconds: Float = 0.15

    static func current() -> FocusedPasswordRecipient? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, axTimeoutSeconds)
        guard let app = copyElement(systemWide, attribute: kAXFocusedApplicationAttribute as CFString) else {
            return nil
        }
        var pid: pid_t = 0
        guard AXUIElementGetPid(app, &pid) == .success, pid > 0 else {
            return nil
        }
        AXUIElementSetMessagingTimeout(app, axTimeoutSeconds)
        let field = copyElement(systemWide, attribute: kAXFocusedUIElementAttribute as CFString)
            ?? copyElement(app, attribute: kAXFocusedUIElementAttribute as CFString)
        let window = field.flatMap { copyElement($0, attribute: kAXWindowAttribute as CFString) }
            ?? copyElement(app, attribute: kAXFocusedWindowAttribute as CFString)
        return resolveRecipient(appProcessID: pid, field: field, window: window)
    }

    static func resolveRecipient(
        appProcessID: pid_t,
        field: AXUIElement?,
        window: AXUIElement?,
        pidOf: (AXUIElement) -> pid_t? = elementProcessID
    ) -> FocusedPasswordRecipient? {
        guard appProcessID > 0 else {
            return nil
        }
        let verifiedField = field.flatMap { pidOf($0) == appProcessID ? $0 : nil }
        let verifiedWindow = window.flatMap { pidOf($0) == appProcessID ? $0 : nil }
        let recipient = FocusedPasswordRecipient(
            processID: appProcessID,
            window: verifiedWindow.map(FocusedAXToken.element),
            field: verifiedField.map(FocusedAXToken.element)
        )
        return recipient.hasVerifiedIdentity ? recipient : nil
    }

    static func elementProcessID(_ element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid > 0 else {
            return nil
        }
        return pid
    }

    private static func copyElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            return nil
        }
        return unsafeDowncast(value, to: AXUIElement.self)
    }
}

enum BoundPasswordFillTarget: Equatable, Sendable {
    case systemPrompt(window: Int, ownerPID: pid_t, recipient: FocusedPasswordRecipient)
    case secureField(recipient: FocusedPasswordRecipient)

    var submitsReturn: Bool {
        switch self {
        case .systemPrompt: true
        case .secureField: false
        }
    }

    var wireTarget: PasswordFillTarget {
        switch self {
        case .systemPrompt: .systemPrompt
        case .secureField: .secureField
        }
    }
}

struct PasswordFillRuntimeGates: Equatable, Sendable {
    let isViewOnly: Bool
    let isAccessibilityTrusted: Bool
    let isCaptureSuppressed: Bool
    let isScreenLockedForInput: Bool
    let unlockSessionState: HostUnlockSessionState
    let isSecureEventInputEnabled: Bool
    let openMacPrompt: OpenMacPrompt?
    let focusedRecipient: FocusedPasswordRecipient?
    let isPeerPaired: Bool
    let sharedWindowOwnerPID: Int32?

    init(
        isViewOnly: Bool,
        isAccessibilityTrusted: Bool,
        isCaptureSuppressed: Bool,
        isScreenLockedForInput: Bool,
        unlockSessionState: HostUnlockSessionState,
        isSecureEventInputEnabled: Bool,
        openMacPrompt: OpenMacPrompt?,
        focusedRecipient: FocusedPasswordRecipient?,
        isPeerPaired: Bool,
        sharedWindowOwnerPID: Int32? = nil
    ) {
        self.isViewOnly = isViewOnly
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.isCaptureSuppressed = isCaptureSuppressed
        self.isScreenLockedForInput = isScreenLockedForInput
        self.unlockSessionState = unlockSessionState
        self.isSecureEventInputEnabled = isSecureEventInputEnabled
        self.openMacPrompt = openMacPrompt
        self.focusedRecipient = focusedRecipient
        self.isPeerPaired = isPeerPaired
        self.sharedWindowOwnerPID = sharedWindowOwnerPID
    }

    var isUnlockedSecureInputReady: Bool {
        !isCaptureSuppressed
            && !isScreenLockedForInput
            && unlockSessionState.isUnlockedOnActiveConsole
            && isSecureEventInputEnabled
            && openMacPrompt?.prompt.isPermissionPrompt != true
            && (sharedWindowOwnerPID == nil || focusedRecipient?.processID == sharedWindowOwnerPID)
    }
}

enum PasswordFillChallengeIssueOutcome: Equatable, Sendable {
    case issued(PasswordFillChallengePayload)
    case refused(PasswordFillStatus)
}

@MainActor
struct PasswordFillExecutionHooks {
    let liveGates: @MainActor () -> PasswordFillRuntimeGates
    let isPeerPaired: @MainActor () async -> Bool
    let releaseAllInputs: @MainActor () async -> Void
    let typePassword: @MainActor (String, Bool, @MainActor () -> Bool) async -> Bool
}

struct ActivePasswordFillChallenge: Equatable {
    let requestID: UUID
    let target: PasswordFillTarget
    let boundTarget: BoundPasswordFillTarget
    let challenge: SingleUseChallenge
}
