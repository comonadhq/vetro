import Carbon.HIToolbox
import CoreGraphics
import CoreProtocol
import Darwin
import Foundation
import InputEngine
import IOKit
import IOKit.pwr_mgt
import Synchronization

enum HostPowerCaller: Hashable, Sendable {
    case session(UUID)
    case quickAction(UUID)
}

final class HostPowerCallGate: Sendable {
    private let armedCallers = Mutex<Set<HostPowerCaller>>([])

    func arm(_ caller: HostPowerCaller) {
        armedCallers.withLock { _ = $0.insert(caller) }
    }

    func disarm(_ caller: HostPowerCaller) {
        armedCallers.withLock { _ = $0.remove(caller) }
    }

    func disarmSessions() {
        armedCallers.withLock { callers in
            callers = callers.filter { caller in
                switch caller {
                case .session:
                    false
                case .quickAction:
                    true
                }
            }
        }
    }

    func disarmAll() {
        armedCallers.withLock { $0.removeAll() }
    }

    func isArmed(_ caller: HostPowerCaller) -> Bool {
        armedCallers.withLock { $0.contains(caller) }
    }

    func runIfArmed(_ caller: HostPowerCaller, perform: () -> Bool) -> Bool? {
        armedCallers.withLock { callers in
            guard callers.contains(caller) else {
                return nil
            }
            return perform()
        }
    }
}

struct HostUnlockSessionState: Equatable, Sendable {
    static let blocked = Self(
        isScreenLocked: false,
        isOnConsole: false,
        isLoginDone: false,
        isSecureEventInputEnabled: false
    )

    let isScreenLocked: Bool
    let isOnConsole: Bool
    let isLoginDone: Bool
    let isSecureEventInputEnabled: Bool

    var isEligibleForRemoteUnlock: Bool {
        isScreenLocked && isOnConsole && isLoginDone && isSecureEventInputEnabled
    }

    var isUnlockedOnActiveConsole: Bool {
        !isScreenLocked && isOnConsole && isLoginDone
    }
}

protocol HostPowerControlPort: Sendable {
    func lockScreen() -> Bool
    func isScreenLocked() -> Bool
    func isScreenLockedForInput() -> Bool
    func isSecureEventInputEnabled() -> Bool
    func unlockSessionState() -> HostUnlockSessionState
    func wakeDisplayForUnlock() -> Bool
    func canSleepSystem() -> Bool
    func sleepSystem() -> Bool
    func timeSinceLocalInput() -> Duration
}

extension HostPowerControlPort {
    func sleepLockedSystem() -> Bool {
        isScreenLocked() && sleepSystem()
    }

    func timeSinceLocalInput() -> Duration {
        .zero
    }

    func isScreenLockedForInput() -> Bool {
        isScreenLocked()
    }

    func isSecureEventInputEnabled() -> Bool {
        false
    }

    func unlockSessionState() -> HostUnlockSessionState {
        HostUnlockSessionState(
            isScreenLocked: isScreenLocked(),
            isOnConsole: false,
            isLoginDone: false,
            isSecureEventInputEnabled: isSecureEventInputEnabled()
        )
    }

    func wakeDisplayForUnlock() -> Bool {
        true
    }
}

struct HostPowerInputSecurityChecker: InputSessionSecurityChecking {
    let powerControlPort: any HostPowerControlPort

    func isScreenLocked() -> Bool {
        powerControlPort.isScreenLockedForInput()
    }

    func isSecureEventInputEnabled() -> Bool {
        powerControlPort.isSecureEventInputEnabled()
    }
}

struct NoOpHostPowerControlPort: HostPowerControlPort {
    func lockScreen() -> Bool {
        false
    }

    func isScreenLocked() -> Bool {
        false
    }

    func wakeDisplayForUnlock() -> Bool {
        false
    }

    func canSleepSystem() -> Bool {
        false
    }

    func sleepSystem() -> Bool {
        false
    }
}

struct SystemHostPowerControlPort: HostPowerControlPort {
    private typealias LockScreenImmediateFn = @convention(c) () -> Void

    private static let loginFrameworkPath = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"

    private let keys: (any HIDEventInjector)?

    init(keys: (any HIDEventInjector)? = nil) {
        self.keys = keys
    }

    func lockScreen() -> Bool {
        if invokeRuntimeLockScreenShim() {
            return true
        }
        return Self.press(Self.lockScreenKey(on: keys?.keyLayout ?? MacKeyLayout()))
    }

    func isScreenLocked() -> Bool {
        guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any],
              let locked = dictionary["CGSSessionScreenIsLocked"] as? Bool
        else {
            return false
        }
        return locked
    }

    func isScreenLockedForInput() -> Bool {
        guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return true
        }
        return (dictionary["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    func isSecureEventInputEnabled() -> Bool {
        IsSecureEventInputEnabled()
    }

    static func unlockSessionState(
        sessionDictionary: [String: Any]?,
        secureEventInputEnabled: Bool
    ) -> HostUnlockSessionState {
        guard let dictionary = sessionDictionary else {
            return .blocked
        }
        return HostUnlockSessionState(
            isScreenLocked: (dictionary["CGSSessionScreenIsLocked"] as? Bool) == true,
            isOnConsole: (dictionary[kCGSessionOnConsoleKey] as? Bool) == true,
            isLoginDone: (dictionary[kCGSessionLoginDoneKey] as? Bool) == true,
            isSecureEventInputEnabled: secureEventInputEnabled
        )
    }

    func unlockSessionState() -> HostUnlockSessionState {
        Self.unlockSessionState(
            sessionDictionary: CGSessionCopyCurrentDictionary() as? [String: Any],
            secureEventInputEnabled: IsSecureEventInputEnabled()
        )
    }

    func wakeDisplayForUnlock() -> Bool {
        var assertionID: IOPMAssertionID = 0
        let status = IOPMAssertionDeclareUserActivity(
            "Vetro Remote Unlock" as CFString,
            kIOPMUserActiveLocal,
            &assertionID
        )
        guard status == kIOReturnSuccess else {
            return false
        }
        _ = IOPMAssertionRelease(assertionID)
        return true
    }

    func canSleepSystem() -> Bool {
        let port = IOPMFindPowerManagement(kIOMainPortDefault)
        guard port != 0 else {
            return false
        }
        IOServiceClose(port)
        return true
    }

    func sleepSystem() -> Bool {
        let port = IOPMFindPowerManagement(kIOMainPortDefault)
        guard port != 0 else {
            return false
        }
        defer { IOServiceClose(port) }
        return IOPMSleepSystem(port) == kIOReturnSuccess
    }

    func timeSinceLocalInput() -> Duration {
        guard let anyInput = CGEventType(rawValue: UInt32.max) else {
            return .zero
        }
        return .seconds(min(
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput),
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
        ))
    }

    private func invokeRuntimeLockScreenShim() -> Bool {
        guard let handle = dlopen(Self.loginFrameworkPath, RTLD_LAZY) else {
            return false
        }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "SACLockScreenImmediate") else {
            return false
        }
        let function = unsafeBitCast(symbol, to: LockScreenImmediateFn.self)
        function()
        return true
    }

    static func lockScreenKey(on layout: MacKeyLayout) -> MacKeyPress {
        layout.press(ofLabel: 0x0C, with: [.control, .command])
    }

    private static func press(_ key: MacKeyPress) -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: key.scancode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: key.scancode, keyDown: false)
        else {
            return false
        }
        let flags = CGEventInjector.cgEventFlags(for: key.modifiers)
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
