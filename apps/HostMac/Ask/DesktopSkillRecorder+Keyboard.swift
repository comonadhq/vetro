import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation

extension DesktopSkillRecorder {
    private struct ControlKey {
        let code: UInt16
        let chars: String?
        let shortcut: Bool
    }

    func recordHardwareKey(
        source: Int64,
        keyCode: UInt16,
        characters: String?,
        hasShortcutModifiers: Bool,
        front expectedFront: FrontApp? = nil,
        capturedField: AccessibilityElement? = nil,
        on mac: HostSessionController
    ) async {
        guard isRecording else { return }
        guard source == 0 else { return noteSyntheticInput() }
        guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
        let key = ControlKey(code: keyCode, chars: characters, shortcut: hasShortcutModifiers)
        if handleControlKey(key, front: expectedFront, field: capturedField, on: mac) { return }
        guard let text = Self.printableCharacters(characters) else { return }
        guard let front = expectedFront ?? mac.frontmostAppObserver.frontApp(),
              front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
            return handleRejectedProtected(on: mac)
        }
        guard await ensureVerifiedTypingField(in: front, expectedField: capturedField, on: mac),
              let target = activeTypingTarget else { return }
        if target.pendingSelectAll { clearTypingForReplacement() }
        guard (typingBuffer + text).utf8.count <= AskWireLimits.maxTypedBytes else { return }
        typingBuffer += text
        lastStepSummary = "Typing in \(target.fieldName)…"
        refreshRecordingState()
    }

    func flushTypingBuffer(on mac: HostSessionController) {
        let raw = typingBuffer
        typingBuffer = ""
        activeTypingTarget?.pendingSelectAll = false
        refreshRecordingState()
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let target = activeTypingTarget else { return }
        recordStepWithAppTransition(
            .typeText(field: target.fieldName, text: raw),
            bundleID: target.bundleID,
            appName: target.appName,
            typingSession: (target.sessionID, true),
            on: mac
        )
    }

    func validateKeyForEnqueue(
        source: Int64,
        keyCode: UInt16,
        characters: String?,
        hasShortcutModifiers: Bool,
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
            let isControl = hasShortcutModifiers || [36, 48, 51, 53, 76, 117, 123, 124, 125, 126].contains(keyCode)
            let text = isControl ? (hasShortcutModifiers ? characters : nil) : Self.printableCharacters(characters)
            guard isControl || text != nil else { return nil }
            return .keyDown(QueuedKey(
                front: front,
                field: focused.element,
                keyCode: keyCode,
                characters: text,
                hasShortcutModifiers: hasShortcutModifiers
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
        if key.shortcut {
            if matchesField { handleShortcutKey(code: key.code, chars: key.chars, on: mac) }
            return true
        }
        if [36, 76, 48, 53].contains(key.code) {
            if matchesField {
                activeTypingTarget?.pendingSelectAll = false
                flushTypingBuffer(on: mac)
                if key.code == 48 { activeTypingTarget = nil }
            }
            return true
        }
        if [123, 124, 125, 126].contains(key.code) {
            if matchesField { activeTypingTarget?.pendingSelectAll = false }
            return true
        }
        guard key.code == 51 || key.code == 117 else { return false }
        handleDeleteKey(code: key.code, front: front, field: field, on: mac)
        return true
    }

    private func handleDeleteKey(
        code: UInt16,
        front: FrontApp?,
        field: AccessibilityElement?,
        on mac: HostSessionController
    ) {
        let owner = front ?? mac.frontmostAppObserver.frontApp()
        guard field != nil, activeTypingTarget?.element == field,
              activeTypingTarget?.bundleID == owner?.app.bundleID.value else { return }
        if activeTypingTarget?.pendingSelectAll == true {
            clearTypingForReplacement()
        } else if code == 51 {
            if !typingBuffer.isEmpty {
                typingBuffer.removeLast()
            } else if let id = activeTypingTarget?.sessionID {
                session.dropLastTypedCharacter(sessionID: id)
            }
            refreshRecordingState()
        }
    }

    private func handleShortcutKey(code: UInt16, chars: String?, on mac: HostSessionController) {
        let lowered = chars?.lowercased()
        let isSelectAll = lowered == "a" || (lowered == nil && code == 0)
        let isCut = lowered == "x" || (lowered == nil && code == 7)
        if isSelectAll {
            activeTypingTarget?.pendingSelectAll = true
        } else if isCut, activeTypingTarget?.pendingSelectAll == true {
            clearTypingForReplacement()
        } else {
            activeTypingTarget?.pendingSelectAll = false
            flushTypingBuffer(on: mac)
        }
    }

    private func clearTypingForReplacement() {
        typingBuffer = ""
        activeTypingTarget?.pendingSelectAll = false
        if let id = activeTypingTarget?.sessionID {
            session.clearTyping(sessionID: id)
        }
        refreshRecordingState()
    }

    private func ensureVerifiedTypingField(
        in front: FrontApp,
        expectedField: AccessibilityElement?,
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
                typingBuffer = ""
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
        guard case let .read(look) = await mac.accessibilityReader.readScreen(front, includeWindowTitle: true),
              recordingGeneration == generation, isRecording, canRecord(on: mac),
              let control = look.control(withElement: targetElement), control.kind == .field
        else {
            activeTypingTarget = nil
            return false
        }
        activeTypingTarget = ActiveTypingTarget(
            bundleID: front.app.bundleID.value,
            appName: front.app.name,
            fieldName: control.name,
            element: targetElement
        )
        return true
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
