import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation

extension DesktopSkillRecorder {
    struct KeyModifiers: OptionSet, Equatable, Sendable {
        let rawValue: UInt8
        static let shortcut = Self(rawValue: 1 << 0)
        static let shift = Self(rawValue: 1 << 1)
        static let option = Self(rawValue: 1 << 2)
        static let control = Self(rawValue: 1 << 3)
    }

    struct QueuedKey {
        let front: FrontApp
        let field: AccessibilityElement?
        let fieldName: String?
        let keyCode: UInt16
        let characters: String?
        let modifiers: KeyModifiers
    }

    enum TypingMoveUnit {
        case char, word, line
    }

    struct TypingLineBuffer {
        var chars: [Character] = []
        var anchor = 0
        var focus = 0

        init(text: String = "") {
            if !text.isEmpty { insert(text) }
        }

        var text: String { String(chars) }
        var isEmpty: Bool { chars.isEmpty }
        var hasSelection: Bool { anchor != focus }
        var selectionRange: Range<Int> { min(anchor, focus) ..< max(anchor, focus) }
        var selectedAll: Bool {
            get { anchor == 0 && focus == chars.count && !chars.isEmpty }
            set {
                if newValue {
                    anchor = 0
                    focus = chars.count
                } else {
                    anchor = focus
                }
            }
        }

        mutating func clear() {
            chars.removeAll()
            anchor = 0
            focus = 0
        }

        mutating func insert(_ value: String) {
            if hasSelection { deleteSelection() }
            for ch in value {
                chars.insert(ch, at: focus)
                focus += 1
            }
            anchor = focus
        }

        mutating func deleteSelection() {
            let range = selectionRange
            guard !range.isEmpty else { return }
            chars.removeSubrange(range)
            anchor = range.lowerBound
            focus = range.lowerBound
        }

        mutating func moveLeft(unit: TypingMoveUnit, extending: Bool) {
            if !extending, hasSelection {
                let edge = min(anchor, focus)
                focus = switch unit {
                case .line: 0
                case .char: edge
                case .word: previousWordBoundary(from: edge)
                }
                anchor = focus
                return
            }
            focus = switch unit {
            case .line: 0
            case .char: max(0, focus - 1)
            case .word: previousWordBoundary(from: focus)
            }
            if !extending { anchor = focus }
        }

        mutating func moveRight(unit: TypingMoveUnit, extending: Bool) {
            if !extending, hasSelection {
                let edge = max(anchor, focus)
                focus = switch unit {
                case .line: chars.count
                case .char: edge
                case .word: nextWordBoundary(from: edge)
                }
                anchor = focus
                return
            }
            focus = switch unit {
            case .line: chars.count
            case .char: min(chars.count, focus + 1)
            case .word: nextWordBoundary(from: focus)
            }
            if !extending { anchor = focus }
        }

        @discardableResult
        mutating func backspace(unit: TypingMoveUnit = .char) -> Bool {
            if hasSelection {
                deleteSelection()
                return true
            }
            guard focus > 0 else { return false }
            let start = switch unit {
            case .line: 0
            case .char: focus - 1
            case .word: previousWordBoundary(from: focus)
            }
            chars.removeSubrange(start ..< focus)
            focus = start
            anchor = start
            return true
        }

        @discardableResult
        mutating func forwardDelete(unit: TypingMoveUnit = .char) -> Bool {
            if hasSelection {
                deleteSelection()
                return true
            }
            guard focus < chars.count else { return false }
            let end = switch unit {
            case .line: chars.count
            case .char: focus + 1
            case .word: nextWordBoundary(from: focus)
            }
            chars.removeSubrange(focus ..< end)
            anchor = focus
            return true
        }

        private func previousWordBoundary(from start: Int) -> Int {
            var idx = start
            while idx > 0, !Self.isWord(chars[idx - 1]) { idx -= 1 }
            while idx > 0, Self.isWord(chars[idx - 1]) { idx -= 1 }
            return idx
        }

        private func nextWordBoundary(from start: Int) -> Int {
            var idx = start
            while idx < chars.count, !Self.isWord(chars[idx]) { idx += 1 }
            while idx < chars.count, Self.isWord(chars[idx]) { idx += 1 }
            return idx
        }

        private static func isWord(_ ch: Character) -> Bool {
            ch.isLetter || ch.isNumber
        }
    }

    private struct ControlKey {
        let code: UInt16
        let chars: String?
        let modifiers: KeyModifiers
    }

    private struct KeyContext {
        let front: FrontApp?
        let field: AccessibilityElement?
        let fieldName: String?
    }

    func recordHardwareKey(_ queued: QueuedKey, on mac: HostSessionController) async {
        await processHardwareKey(
            source: 0,
            key: ControlKey(code: queued.keyCode, chars: queued.characters, modifiers: queued.modifiers),
            context: KeyContext(front: queued.front, field: queued.field, fieldName: queued.fieldName),
            on: mac
        )
    }

    func recordHardwareKey(
        source: Int64,
        keyCode: UInt16,
        characters: String?,
        hasShortcutModifiers: Bool,
        on mac: HostSessionController
    ) async {
        let mods: KeyModifiers = hasShortcutModifiers ? [.shortcut] : []
        await processHardwareKey(
            source: source,
            key: ControlKey(code: keyCode, chars: characters, modifiers: mods),
            context: KeyContext(front: nil, field: nil, fieldName: nil),
            on: mac
        )
    }

    private func processHardwareKey(
        source: Int64,
        key: ControlKey,
        context: KeyContext,
        on mac: HostSessionController
    ) async {
        guard isRecording else { return }
        guard source == 0 else { return noteSyntheticInput() }
        guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
        if handleControlKey(key, front: context.front, field: context.field, on: mac) { return }
        guard let text = Self.printableCharacters(key.chars) else { return }
        guard let front = context.front ?? mac.frontmostAppObserver.frontApp(),
              front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
            return handleRejectedProtected(on: mac)
        }
        guard await ensureVerifiedTypingField(
            in: front,
            expectedField: context.field,
            expectedFieldName: context.fieldName,
            on: mac
        ), let target = activeTypingTarget else { return }
        let replaced = typingLine.hasSelection ? String(typingLine.chars[typingLine.selectionRange]).utf8.count : 0
        guard (typingLine.text.utf8.count - replaced + text.utf8.count) <= AskWireLimits.maxTypedBytes else { return }
        typingLine.insert(text)
        lastStepSummary = "Typing in \(target.fieldName)…"
        refreshRecordingState()
    }

    func flushTypingBuffer(on mac: HostSessionController, clearBuffer: Bool = true) {
        let raw = typingLine.text
        if clearBuffer {
            typingLine.clear()
        } else {
            typingLine.selectedAll = false
        }
        defer { refreshRecordingState() }
        guard let target = activeTypingTarget else { return }
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            session.clearTyping(sessionID: target.sessionID)
            return
        }
        recordStepWithAppTransition(
            .typeText(field: target.fieldName, text: raw),
            in: StepApp(bundleID: target.bundleID, name: target.appName),
            typingSession: (target.sessionID, false),
            on: mac
        )
    }

    func validateKeyForEnqueue(
        source: Int64,
        keyCode: UInt16,
        characters: String?,
        modifiers: KeyModifiers,
        on mac: HostSessionController
    ) -> QueuedInput? {
        guard source == 0 else {
            noteSyntheticInput()
            return nil
        }
        guard let front = mac.frontmostAppObserver.frontApp() else { return nil }
        guard front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
            return .rejectedProtected
        }
        let focus = mac.accessibilityReader.immediateTextFocus(in: front.processID, isTerminal: false)
        switch focus {
        case .password: return .rejectedSecure
        case .noField, nil: return nil
        case let .field(focused):
            let controlCodes: Set<UInt16> = [36, 48, 51, 53, 76, 115, 117, 119, 123, 124, 125, 126]
            let isChord = !modifiers.isDisjoint(with: [.shortcut, .control])
            let isControl = isChord || controlCodes.contains(keyCode)
            let text = isControl ? (isChord ? characters : nil) : Self.printableCharacters(characters)
            guard isControl || text != nil else { return nil }
            let capturedName: String?
            if activeTypingTarget?.element == focused.element {
                capturedName = activeTypingTarget?.fieldName
            } else if case let .native(name) = mac.accessibilityReader.immediateFieldCheck(
                for: focused.element, in: front
            ) {
                capturedName = name
            } else {
                return nil
            }
            return .keyDown(QueuedKey(
                front: front,
                field: focused.element,
                fieldName: capturedName,
                keyCode: keyCode,
                characters: text,
                modifiers: modifiers
            ))
        }
    }

    private func handleControlKey(
        _ key: ControlKey,
        front: FrontApp?,
        field: AccessibilityElement?,
        on mac: HostSessionController
    ) -> Bool {
        let matchesField = field == nil || activeTypingTarget?.element == field
        if !key.modifiers.isDisjoint(with: [.shortcut, .control]) {
            if matchesField { handleShortcutKey(key, front: front, field: field, on: mac) }
            return true
        }
        if [36, 76, 48, 53].contains(key.code) {
            if matchesField {
                flushTypingBuffer(on: mac)
                activeTypingTarget = nil
            }
            return true
        }
        if handleNavigationKey(code: key.code, modifiers: key.modifiers, matchesField: matchesField) { return true }
        guard key.code == 51 || key.code == 117 else { return false }
        handleDeleteKey(code: key.code, modifiers: key.modifiers, front: front, field: field, on: mac)
        return true
    }

    private func handleNavigationKey(code: UInt16, modifiers: KeyModifiers, matchesField: Bool) -> Bool {
        let unit: TypingMoveUnit = modifiers.contains(.option) ? .word : .char
        let extending = modifiers.contains(.shift)
        switch code {
        case 123: if matchesField { typingLine.moveLeft(unit: unit, extending: extending) }
        case 124: if matchesField { typingLine.moveRight(unit: unit, extending: extending) }
        case 115, 126: if matchesField { typingLine.moveLeft(unit: .line, extending: extending) }
        case 119, 125: if matchesField { typingLine.moveRight(unit: .line, extending: extending) }
        default: return false
        }
        return true
    }

    private func handleDeleteKey(
        code: UInt16,
        modifiers: KeyModifiers,
        front: FrontApp?,
        field: AccessibilityElement?,
        on mac: HostSessionController
    ) {
        let owner = front ?? mac.frontmostAppObserver.frontApp()
        guard field != nil, activeTypingTarget?.element == field,
              activeTypingTarget?.bundleID == owner?.app.bundleID.value else { return }
        let unit: TypingMoveUnit = modifiers.contains(.shortcut)
            ? .line
            : modifiers.contains(.option) ? .word : .char
        if code == 51 {
            if !typingLine.backspace(unit: unit), typingLine.isEmpty, let id = activeTypingTarget?.sessionID {
                session.dropLastTypedCharacter(sessionID: id)
            }
        } else {
            typingLine.forwardDelete(unit: unit)
        }
        if typingLine.isEmpty, let id = activeTypingTarget?.sessionID {
            session.clearTyping(sessionID: id)
        }
        refreshRecordingState()
    }

    private func handleShortcutKey(
        _ key: ControlKey,
        front: FrontApp?,
        field: AccessibilityElement?,
        on mac: HostSessionController
    ) {
        if key.modifiers.contains(.control) {
            guard !key.modifiers.contains(.shortcut) else {
                return flushTypingBuffer(on: mac, clearBuffer: false)
            }
            return handleControlChordKey(key, front: front, field: field, on: mac)
        }
        let lowered = key.chars?.lowercased()
        let plainCmd = !key.modifiers.contains(.shift) && !key.modifiers.contains(.option)
        if plainCmd, lowered == "a" || (lowered == nil && key.code == 0) {
            typingLine.selectedAll = true
        } else if plainCmd, lowered == "c" || (lowered == nil && key.code == 8) {
            return
        } else if plainCmd, lowered == "x" || (lowered == nil && key.code == 7), typingLine.hasSelection {
            typingLine.deleteSelection()
            if typingLine.isEmpty, let id = activeTypingTarget?.sessionID { session.clearTyping(sessionID: id) }
            refreshRecordingState()
        } else if key.code == 123 || key.code == 126 {
            typingLine.moveLeft(unit: .line, extending: key.modifiers.contains(.shift))
        } else if key.code == 124 || key.code == 125 {
            typingLine.moveRight(unit: .line, extending: key.modifiers.contains(.shift))
        } else if key.code == 51 || key.code == 117 {
            handleDeleteKey(code: key.code, modifiers: key.modifiers, front: front, field: field, on: mac)
        } else {
            flushTypingBuffer(on: mac, clearBuffer: false)
        }
    }

    private func handleControlChordKey(
        _ key: ControlKey,
        front: FrontApp?,
        field: AccessibilityElement?,
        on mac: HostSessionController
    ) {
        guard !key.modifiers.contains(.option) else { return flushTypingBuffer(on: mac, clearBuffer: false) }
        let letter = Self.controlLetter(key.chars)
        let extending = key.modifiers.contains(.shift)
        switch (letter, key.code) {
        case ("a", _), (nil, 0): typingLine.moveLeft(unit: .line, extending: extending)
        case ("e", _), (nil, 14): typingLine.moveRight(unit: .line, extending: extending)
        case ("b", _), (nil, 11): typingLine.moveLeft(unit: .char, extending: extending)
        case ("f", _), (nil, 3): typingLine.moveRight(unit: .char, extending: extending)
        case ("h", _) where !extending, (nil, 4) where !extending:
            handleDeleteKey(code: 51, modifiers: [], front: front, field: field, on: mac)
        case ("d", _) where !extending, (nil, 2) where !extending:
            handleDeleteKey(code: 117, modifiers: [], front: front, field: field, on: mac)
        case ("k", _) where !extending, (nil, 40) where !extending:
            handleDeleteKey(code: 117, modifiers: [.shortcut], front: front, field: field, on: mac)
        default: flushTypingBuffer(on: mac, clearBuffer: false)
        }
    }

    private static func controlLetter(_ chars: String?) -> String? {
        guard let chars, chars.unicodeScalars.count == 1, let scalar = chars.unicodeScalars.first else {
            return chars?.lowercased()
        }
        if (1 ... 26).contains(scalar.value), let letter = UnicodeScalar(scalar.value + 96) { return String(letter) }
        return chars.lowercased()
    }

    private func ensureVerifiedTypingField(
        in front: FrontApp,
        expectedField: AccessibilityElement?,
        expectedFieldName: String?,
        on mac: HostSessionController
    ) async -> Bool {
        let generation = recordingGeneration
        let targetElement: AccessibilityElement
        if let expectedField {
            targetElement = expectedField
        } else {
            let focus = await mac.accessibilityReader.textFocus(in: front.processID, isTerminal: false)
            guard recordingGeneration == generation, isRecording else { return false }
            guard canRecord(on: mac) else {
                abortForSecurityBoundary(on: mac)
                return false
            }
            guard mac.frontmostAppObserver.frontApp() == front else { return false }
            switch focus {
            case .password:
                typingLine.clear()
                activeTypingTarget = nil
                session.recordSkippedSecure()
                refreshRecordingState()
                return false
            case .noField, nil:
                flushTypingBuffer(on: mac)
                activeTypingTarget = nil
                return false
            case let .field(focused):
                targetElement = focused.element
            }
        }
        if activeTypingTarget?.element == targetElement, activeTypingTarget?.bundleID == front.app.bundleID.value {
            return true
        }
        flushTypingBuffer(on: mac)
        guard isRecording else { return false }
        if let capturedName = expectedFieldName, expectedField != nil {
            setTypingTarget(front: front, fieldName: capturedName, element: targetElement)
            return true
        }
        let screen = await mac.accessibilityReader.readScreen(front, includeWindowTitle: true)
        guard recordingGeneration == generation, isRecording else { return false }
        guard canRecord(on: mac), case let .read(look) = screen, !look.reading.isQuestion,
              let control = look.control(withElement: targetElement),
              control.kind == .field, !control.isInWebPage, !control.isMadeByPage else {
            activeTypingTarget = nil
            return false
        }
        setTypingTarget(front: front, fieldName: control.name, element: targetElement)
        return true
    }

    private func setTypingTarget(front: FrontApp, fieldName: String, element: AccessibilityElement) {
        activeTypingTarget = ActiveTypingTarget(
            bundleID: front.app.bundleID.value,
            appName: front.app.name,
            fieldName: fieldName,
            element: element
        )
    }

    static func printableCharacters(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let valid = raw.unicodeScalars.allSatisfy {
            let cat = $0.properties.generalCategory
            return cat != .control && cat != .privateUse && !$0.properties.isBidiControl && $0.value >= 0x20
        }
        return valid ? raw : nil
    }
}
