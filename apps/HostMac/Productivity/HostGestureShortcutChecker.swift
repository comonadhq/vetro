import CoreFoundation
import CoreProtocol
import Foundation
import InputEngine

struct RawSymbolicHotKeyEntry: Equatable, Sendable {
    let isEnabled: Bool
    let virtualKeyCode: UInt16?
    let modifierMask: UInt64?
}

enum SymbolicHotKeyReadError: Error, Equatable, Sendable {
    case domainUnavailable
    case invalidFormat(String)

    var userMessage: String {
        switch self {
        case .domainUnavailable:
            "Could not read macOS keyboard shortcut settings. Gesture shortcuts could not be checked."
        case let .invalidFormat(detail):
            "Could not parse macOS keyboard shortcut settings: \(detail)"
        }
    }
}

protocol SymbolicHotKeyReading: Sendable {
    func readSymbolicHotKeys() -> Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError>
}

enum HostGestureShortcutIssueKind: Equatable, Sendable {
    case disabled
    case remapped(actual: SystemShortcut)
    case unverified
}

struct HostGestureShortcutWarning: Equatable, Identifiable, Sendable {
    let action: SystemAction
    let symbolicHotKeyID: Int
    let gestureName: String
    let swipeDescription: String
    let expectedShortcut: SystemShortcut
    let kind: HostGestureShortcutIssueKind

    var id: SystemAction {
        action
    }

    var detailMessage: String {
        switch kind {
        case .disabled:
            "\(swipeDescription) will not work because \(gestureName) is switched off. "
                + "Vetro sends \(expectedShortcut.displayDescription)."
        case let .remapped(actual):
            "\(gestureName) is remapped to \(actual.displayDescription). "
                + "Vetro still sends \(expectedShortcut.displayDescription) for \(swipeDescription.lowercased()), "
                + "not the remapped shortcut."
        case .unverified:
            "\(gestureName) could not be verified because its macOS shortcut setting is missing. "
                + "Vetro sends \(expectedShortcut.displayDescription) for \(swipeDescription.lowercased())."
        }
    }
}

enum HostGestureShortcutCheckResult: Equatable, Sendable {
    case unchecked
    case allMatching
    case warnings([HostGestureShortcutWarning])
    case failed(String)

    var hasAlert: Bool {
        switch self {
        case .unchecked, .allMatching:
            false
        case let .warnings(items):
            !items.isEmpty
        case .failed:
            true
        }
    }
}

enum HostGestureShortcutChecker {
    struct CheckedShortcutSpec: Equatable, Sendable {
        let action: SystemAction
        let symbolicHotKeyID: Int
        let gestureName: String
        let swipeDescription: String
        let expectedShortcut: SystemShortcut
    }

    private static let capsLockMask: UInt64 = 1 << 16
    private static let shiftMask: UInt64 = 1 << 17
    private static let controlMask: UInt64 = 1 << 18
    private static let optionMask: UInt64 = 1 << 19
    private static let commandMask: UInt64 = 1 << 20
    private static let unassignedKeyCode: UInt16 = 65535

    static let checkedSpecs: [CheckedShortcutSpec] = SystemShortcutTable.gestureShortcutActions.compactMap { action in
        guard let expected = SystemShortcutTable.systemShortcut(for: action),
              let metadata = metadata(for: action)
        else {
            return nil
        }
        return CheckedShortcutSpec(
            action: action,
            symbolicHotKeyID: metadata.id,
            gestureName: metadata.gestureName,
            swipeDescription: metadata.swipeDescription,
            expectedShortcut: expected
        )
    }

    static let checkedSymbolicHotKeyIDs: Set<Int> = Set(checkedSpecs.map(\.symbolicHotKeyID))

    static func decodeModifiers(from rawMask: UInt64) -> KeyModifiers {
        var modifiers: KeyModifiers = []
        if rawMask & capsLockMask != 0 {
            modifiers.insert(.capsLock)
        }
        if rawMask & shiftMask != 0 {
            modifiers.insert(.shift)
        }
        if rawMask & controlMask != 0 {
            modifiers.insert(.control)
        }
        if rawMask & optionMask != 0 {
            modifiers.insert(.option)
        }
        if rawMask & commandMask != 0 {
            modifiers.insert(.command)
        }
        return modifiers
    }

    static func evaluate(
        _ readResult: Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError>
    ) -> HostGestureShortcutCheckResult {
        let entries: [Int: RawSymbolicHotKeyEntry]
        switch readResult {
        case let .failure(error):
            return .failed(error.userMessage)
        case let .success(parsed):
            guard !parsed.isEmpty else {
                return .failed(SymbolicHotKeyReadError.domainUnavailable.userMessage)
            }
            entries = parsed
        }

        var warnings: [HostGestureShortcutWarning] = []
        for spec in checkedSpecs {
            guard let entry = entries[spec.symbolicHotKeyID] else {
                warnings.append(HostGestureShortcutWarning(
                    action: spec.action,
                    symbolicHotKeyID: spec.symbolicHotKeyID,
                    gestureName: spec.gestureName,
                    swipeDescription: spec.swipeDescription,
                    expectedShortcut: spec.expectedShortcut,
                    kind: .unverified
                ))
                continue
            }
            guard entry.isEnabled, let keyCode = entry.virtualKeyCode, keyCode != unassignedKeyCode else {
                warnings.append(HostGestureShortcutWarning(
                    action: spec.action,
                    symbolicHotKeyID: spec.symbolicHotKeyID,
                    gestureName: spec.gestureName,
                    swipeDescription: spec.swipeDescription,
                    expectedShortcut: spec.expectedShortcut,
                    kind: .disabled
                ))
                continue
            }
            let actualModifiers = decodeModifiers(from: entry.modifierMask ?? 0)
            let actual = SystemShortcut(scancode: keyCode, modifiers: actualModifiers)
            if actual != spec.expectedShortcut {
                warnings.append(HostGestureShortcutWarning(
                    action: spec.action,
                    symbolicHotKeyID: spec.symbolicHotKeyID,
                    gestureName: spec.gestureName,
                    swipeDescription: spec.swipeDescription,
                    expectedShortcut: spec.expectedShortcut,
                    kind: .remapped(actual: actual)
                ))
            }
        }
        return warnings.isEmpty ? .allMatching : .warnings(warnings)
    }

    static func parseHotKeysDictionary(
        _ rawObject: Any?
    ) -> Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError> {
        guard let dictionary = rawObject as? [String: Any], !dictionary.isEmpty else {
            return .failure(.domainUnavailable)
        }
        var parsed: [Int: RawSymbolicHotKeyEntry] = [:]
        for id in checkedSymbolicHotKeyIDs {
            guard let rawEntry = dictionary[String(id)] else {
                continue
            }
            switch parseEntry(rawEntry, id: id) {
            case let .success(entry):
                parsed[id] = entry
            case let .failure(error):
                return .failure(error)
            }
        }
        return .success(parsed)
    }

    static func defaultMatchingEntries() -> [Int: RawSymbolicHotKeyEntry] {
        var entries: [Int: RawSymbolicHotKeyEntry] = [:]
        for spec in checkedSpecs {
            var mask: UInt64 = 0x800000
            if spec.expectedShortcut.modifiers.contains(.control) {
                mask |= controlMask
            }
            if spec.expectedShortcut.modifiers.contains(.option) {
                mask |= optionMask
            }
            if spec.expectedShortcut.modifiers.contains(.shift) {
                mask |= shiftMask
            }
            if spec.expectedShortcut.modifiers.contains(.command) {
                mask |= commandMask
            }
            entries[spec.symbolicHotKeyID] = RawSymbolicHotKeyEntry(
                isEnabled: true,
                virtualKeyCode: spec.expectedShortcut.scancode,
                modifierMask: mask
            )
        }
        return entries
    }

    private static func parseEntry(
        _ rawEntry: Any,
        id: Int
    ) -> Result<RawSymbolicHotKeyEntry, SymbolicHotKeyReadError> {
        guard let entryDict = rawEntry as? [String: Any],
              let enabledNumber = entryDict["enabled"] as? NSNumber
        else {
            return .failure(.invalidFormat("Missing enabled state for shortcut \(id)."))
        }
        let isEnabled = enabledNumber.boolValue
        guard isEnabled else {
            return .success(RawSymbolicHotKeyEntry(isEnabled: false, virtualKeyCode: nil, modifierMask: nil))
        }
        guard let valueDict = entryDict["value"] as? [String: Any],
              let params = valueDict["parameters"] as? [NSNumber],
              params.count >= 3
        else {
            return .failure(.invalidFormat("Missing parameters for shortcut \(id)."))
        }
        let rawKeyCode = params[1].int64Value
        let rawModifierMask = params[2].int64Value
        guard rawKeyCode >= 0, rawKeyCode <= Int64(UInt16.max), rawModifierMask >= 0 else {
            return .failure(.invalidFormat("Out-of-range parameters for shortcut \(id)."))
        }
        let keyCode = UInt16(rawKeyCode)
        return .success(RawSymbolicHotKeyEntry(
            isEnabled: true,
            virtualKeyCode: keyCode == unassignedKeyCode ? nil : keyCode,
            modifierMask: UInt64(rawModifierMask)
        ))
    }

    private struct ShortcutMetadata {
        let id: Int
        let gestureName: String
        let swipeDescription: String
    }

    private static func metadata(for action: SystemAction) -> ShortcutMetadata? {
        switch action {
        case .missionControl:
            ShortcutMetadata(id: 32, gestureName: "Mission Control", swipeDescription: "Three-finger swipe up")
        case .appExpose:
            ShortcutMetadata(id: 33, gestureName: "App Exposé", swipeDescription: "Three-finger swipe down")
        case .spaceLeft:
            ShortcutMetadata(id: 79, gestureName: "Move left a space", swipeDescription: "Three-finger swipe right")
        case .spaceRight:
            ShortcutMetadata(id: 81, gestureName: "Move right a space", swipeDescription: "Three-finger swipe left")
        case .showDesktop:
            ShortcutMetadata(id: 36, gestureName: "Show Desktop", swipeDescription: "Four-finger swipe down")
        case .spotlight, .appSwitcher, .showApps, .brightnessDown, .brightnessUp,
             .mediaPrevious, .mediaPlayPause, .mediaNext, .volumeMute, .volumeDown, .volumeUp:
            nil
        }
    }
}

struct SystemSymbolicHotKeyReader: SymbolicHotKeyReading {
    private static let domainName = "com.apple.symbolichotkeys"
    private static let hotKeysKey = "AppleSymbolicHotKeys"

    func readSymbolicHotKeys() -> Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError> {
        let domain = Self.domainName as CFString
        let key = Self.hotKeysKey as CFString
        CFPreferencesAppSynchronize(domain)
        let rawValue = CFPreferencesCopyAppValue(key, domain)
        return HostGestureShortcutChecker.parseHotKeysDictionary(rawValue)
    }
}

struct MatchingSymbolicHotKeyReader: SymbolicHotKeyReading {
    func readSymbolicHotKeys() -> Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError> {
        .success(HostGestureShortcutChecker.defaultMatchingEntries())
    }
}
