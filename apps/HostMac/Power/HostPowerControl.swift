import Carbon.HIToolbox
import CoreGraphics
import Darwin
import Foundation
import InputEngine
import IOKit
import IOKit.pwr_mgt
import Synchronization

final class HostSleepGate: Sendable {
    private let armedSessionID = Mutex<UUID?>(nil)

    func arm(sessionID: UUID) {
        armedSessionID.withLock { $0 = sessionID }
    }

    func disarm(ifMatching sessionID: UUID? = nil) {
        armedSessionID.withLock { current in
            if let sessionID, current != sessionID {
                return
            }
            current = nil
        }
    }

    func isArmed(for sessionID: UUID) -> Bool {
        armedSessionID.withLock { $0 == sessionID }
    }

    func runIfArmed(for sessionID: UUID, perform: () -> Bool) -> Bool? {
        armedSessionID.withLock { current in
            guard current == sessionID else {
                return nil
            }
            return perform()
        }
    }
}

protocol HostPowerControlPort: Sendable {
    func lockScreen() -> Bool
    func isScreenLocked() -> Bool
    func isScreenLockedForInput() -> Bool
    func isSecureEventInputEnabled() -> Bool
    func wakeDisplayForUnlock() -> Bool
    func canSleepSystem() -> Bool
    func sleepSystem() -> Bool
}

extension HostPowerControlPort {
    func isScreenLockedForInput() -> Bool {
        isScreenLocked()
    }

    func isSecureEventInputEnabled() -> Bool {
        false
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

    private let fallbackLockShortcut: @Sendable () -> Bool

    init(fallbackLockShortcut: @escaping @Sendable () -> Bool = Self.postDefaultLockScreenShortcut) {
        self.fallbackLockShortcut = fallbackLockShortcut
    }

    func lockScreen() -> Bool {
        if invokeRuntimeLockScreenShim() {
            return true
        }
        return fallbackLockShortcut()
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

    private static func postDefaultLockScreenShortcut() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x0C, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x0C, keyDown: false)
        else {
            return false
        }
        let flags: CGEventFlags = [.maskControl, .maskCommand]
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
