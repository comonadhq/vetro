import AccessibilityReader
import AppKit
import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation

extension DesktopSkillRecorder {
    func enqueueHardwareInput(_ input: HardwareInput, on mac: HostSessionController) {
        guard isRecording, !isFinishing else { return }
        guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
        guard let queued = validateForEnqueue(input, on: mac) else { return }
        inputQueue.append(queued)
        refreshRecordingState()
        guard inputDrainTask == nil else { return }
        let generation = recordingGeneration
        inputDrainTask = Task { [weak self, weak mac] in
            defer {
                if self?.recordingGeneration == generation { self?.inputDrainTask = nil }
            }
            while let self, let mac, self.recordingGeneration == generation, self.isRecording,
                  !self.inputQueue.isEmpty {
                let next = self.inputQueue.removeFirst()
                await self.processQueuedInput(next, on: mac)
            }
        }
    }

    func drainHardwareInput() async {
        while let task = inputDrainTask {
            await task.value
        }
    }

    func recordHardwareMouseDown(
        source: Int64,
        at point: CGPoint,
        front expectedFront: FrontApp? = nil,
        captured: AccessibilityReader.ImmediateClickTarget? = nil,
        on mac: HostSessionController
    ) async {
        guard isRecording else { return }
        guard source == 0 else { return noteSyntheticInput() }
        guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
        if isInsideAskPanel(point, on: mac) { return }
        guard let front = expectedFront ?? mac.frontmostAppObserver.frontApp() else { return }
        guard front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
            return handleRejectedProtected(on: mac)
        }
        guard mac.frontmostAppObserver.frontApp() == front else { return }
        let generation = recordingGeneration
        pendingSwitch = nil
        let answer = await mac.accessibilityReader.readScreen(front, includeWindowTitle: true)
        guard case let .read(look) = answer, recordingGeneration == generation, isRecording else { return }
        guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
        guard mac.frontmostAppObserver.frontApp() == front, !look.reading.isQuestion else {
            flushTypingBuffer(on: mac)
            activeTypingTarget = nil
            return
        }
        resolveAndApplyClick(at: point, in: look, front: front, captured: captured, on: mac)
    }

    func recordHardwareMouseUp(
        source: Int64,
        at point: CGPoint,
        front expectedFront: FrontApp? = nil,
        on mac: HostSessionController
    ) async {
        guard isRecording, source == 0 else { return }
        guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
        guard let pending = pendingSwitch else { return }
        pendingSwitch = nil
        guard expectedFront == nil || expectedFront == pending.front, pending.generation == recordingGeneration,
              pending.frame.contains(point) else { return }
        await confirmSwitchState(pending, on: mac)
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
        if handleControlKey(
            keyCode,
            shortcut: hasShortcutModifiers,
            front: expectedFront,
            field: capturedField,
            on: mac
        ) {
            return
        }
        guard let text = Self.printableCharacters(characters) else { return }
        guard let front = expectedFront ?? mac.frontmostAppObserver.frontApp(),
              front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
            return handleRejectedProtected(on: mac)
        }
        guard await ensureVerifiedTypingField(in: front, expectedField: capturedField, on: mac),
              let target = activeTypingTarget,
              (typingBuffer + text).utf8.count <= AskWireLimits.maxTypedBytes else { return }
        typingBuffer += text
        lastStepSummary = "Typing in \(target.fieldName)…"
        refreshRecordingState()
    }

    private func handleControlKey(
        _ keyCode: UInt16, shortcut: Bool, front: FrontApp?, field: AccessibilityElement?, on mac: HostSessionController
    ) -> Bool {
        if shortcut || [36, 76, 48, 53].contains(keyCode) {
            if field == nil || activeTypingTarget?.element == field {
                flushTypingBuffer(on: mac)
                if keyCode == 48 { activeTypingTarget = nil }
            }
            return true
        }
        guard keyCode == 51 else { return false }
        let owner = front ?? mac.frontmostAppObserver.frontApp()
        if field != nil, activeTypingTarget?.element == field,
           activeTypingTarget?.bundleID == owner?.app.bundleID.value, !typingBuffer.isEmpty {
            typingBuffer.removeLast()
            refreshRecordingState()
        }
        return true
    }

    func recordHardwareScroll(
        source: Int64,
        down: Bool,
        front expectedFront: FrontApp? = nil,
        on mac: HostSessionController
    ) {
        guard isRecording else { return }
        guard source == 0 else { return noteSyntheticInput() }
        guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
        flushTypingBuffer(on: mac)
        guard let front = expectedFront ?? mac.frontmostAppObserver.frontApp() else { return }
        guard front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
            return handleRejectedProtected(on: mac)
        }
        recordStepWithAppTransition(
            .scroll(down: down),
            bundleID: front.app.bundleID.value,
            appName: front.app.name,
            on: mac
        )
    }

    func flushTypingBuffer(on mac: HostSessionController) {
        let raw = typingBuffer
        typingBuffer = ""
        refreshRecordingState()
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let target = activeTypingTarget else { return }
        recordStepWithAppTransition(
            .typeText(field: target.fieldName, text: raw),
            bundleID: target.bundleID,
            appName: target.appName,
            typingSessionID: target.sessionID,
            on: mac
        )
    }
}

private extension DesktopSkillRecorder {
    func validateForEnqueue(_ input: HardwareInput, on mac: HostSessionController) -> QueuedInput? {
        switch input {
        case let .mouseDown(source, point):
            guard source == 0 else { noteSyntheticInput()
                return nil
            }
            if isInsideAskPanel(point, on: mac) { return nil }
            guard let front = mac.frontmostAppObserver.frontApp() else { return nil }
            guard front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
                return .rejectedProtected
            }
            let target = mac.accessibilityReader.immediateClickTarget(at: point, in: front)
            return .mouseDown(front: front, point: point, target: target)
        case let .mouseUp(source, point):
            guard source == 0, let front = mac.frontmostAppObserver.frontApp(), front.canAsk,
                  mac.ask.services.preferences.permits(front.app.bundleID.value) else { return nil }
            return .mouseUp(front: front, point: point)
        case let .scroll(source, down):
            guard source == 0 else { noteSyntheticInput()
                return nil
            }
            guard let front = mac.frontmostAppObserver.frontApp() else { return nil }
            guard front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
                return .rejectedProtected
            }
            return .scroll(front: front, down: down)
        case let .keyDown(source, keyCode, characters, hasShortcutModifiers):
            return validateKeyForEnqueue(
                source: source,
                keyCode: keyCode,
                characters: characters,
                hasShortcutModifiers: hasShortcutModifiers,
                on: mac
            )
        }
    }

    func validateKeyForEnqueue(
        source: Int64,
        keyCode: UInt16,
        characters: String?,
        hasShortcutModifiers: Bool,
        on mac: HostSessionController
    ) -> QueuedInput? {
        guard source == 0 else { noteSyntheticInput()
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
            let isControl = hasShortcutModifiers || keyCode == 51 || [36, 76, 48, 53].contains(keyCode)
            let text = isControl ? nil : Self.printableCharacters(characters)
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

    func processQueuedInput(_ queued: QueuedInput, on mac: HostSessionController) async {
        switch queued {
        case let .mouseDown(front, point, target):
            await recordHardwareMouseDown(source: 0, at: point, front: front, captured: target, on: mac)
        case let .mouseUp(front, point):
            await recordHardwareMouseUp(source: 0, at: point, front: front, on: mac)
        case let .keyDown(key):
            await recordHardwareKey(
                source: 0,
                keyCode: key.keyCode,
                characters: key.characters,
                hasShortcutModifiers: key.hasShortcutModifiers,
                front: key.front,
                capturedField: key.field,
                on: mac
            )
        case let .scroll(front, down):
            recordHardwareScroll(source: 0, down: down, front: front, on: mac)
        case .rejectedProtected:
            handleRejectedProtected(on: mac)
        case .rejectedSecure:
            typingBuffer = ""
            activeTypingTarget = nil
            session.recordSkippedSecure()
            refreshRecordingState()
        }
    }

    func handleRejectedProtected(on mac: HostSessionController) {
        flushTypingBuffer(on: mac)
        activeTypingTarget = nil
        session.recordSkippedProtected()
        refreshRecordingState()
    }

    func noteSyntheticInput() {
        session.recordSkippedSynthetic()
        refreshRecordingState()
    }

    struct ClickedTarget {
        let element: AccessibilityElement
        let kind: AskTargetKind
        let name: String
        let frame: CGRect
        let isOn: Bool?
    }

    func resolveAndApplyClick(
        at point: CGPoint,
        in look: ScreenLook,
        front: FrontApp,
        captured: AccessibilityReader.ImmediateClickTarget?,
        on mac: HostSessionController
    ) {
        let target: ClickedTarget?
        if let cap = captured {
            if let live = look.control(withElement: cap.element) {
                guard !live.isInWebPage, !live.isMadeByPage else { return }
                let box = look.frame(of: live) ?? .zero
                target = .init(
                    element: cap.element,
                    kind: live.kind,
                    name: live.name,
                    frame: box,
                    isOn: cap.isOn ?? live.isOn
                )
            } else {
                let box = CGRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48)
                target = cap.name.isEmpty ? nil :
                    .init(element: cap.element, kind: cap.kind, name: cap.name, frame: box, isOn: cap.isOn)
            }
        } else if let ctrl = Self.hitControl(at: point, in: look), let el = look.element(for: ctrl) {
            let box = look.frame(of: ctrl) ?? .zero
            target = .init(element: el, kind: ctrl.kind, name: ctrl.name, frame: box, isOn: ctrl.isOn)
        } else {
            target = nil
        }
        guard let target else {
            flushTypingBuffer(on: mac)
            activeTypingTarget = nil
            return
        }
        applyClickedTarget(target, front: front, on: mac)
    }

    func applyClickedTarget(_ target: ClickedTarget, front: FrontApp, on mac: HostSessionController) {
        if target.kind == .field {
            if activeTypingTarget?.element != target.element {
                flushTypingBuffer(on: mac)
                guard isRecording else { return }
                activeTypingTarget = ActiveTypingTarget(
                    bundleID: front.app.bundleID.value,
                    appName: front.app.name,
                    fieldName: target.name,
                    element: target.element
                )
            }
            return
        }
        flushTypingBuffer(on: mac)
        activeTypingTarget = nil
        guard isRecording else { return }
        if target.kind == .onOffSwitch {
            pendingSwitch = PendingSwitch(
                generation: recordingGeneration,
                front: front,
                element: target.element,
                name: target.name,
                frame: target.frame,
                beforeIsOn: target.isOn
            )
            return
        }
        recordStepWithAppTransition(
            .press(name: target.name),
            bundleID: front.app.bundleID.value,
            appName: front.app.name,
            on: mac
        )
    }

    func confirmSwitchState(_ pending: PendingSwitch, on mac: HostSessionController) async {
        for delay in [0, 40, 80] {
            if delay > 0 {
                guard await (try? Task.sleep(for: .milliseconds(delay))) != nil else { return }
            }
            guard recordingGeneration == pending.generation, isRecording else { return }
            guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
            let current = await mac.accessibilityReader.switchState(of: pending.element, in: pending.front)
            guard recordingGeneration == pending.generation, isRecording else { return }
            guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
            guard mac.frontmostAppObserver.frontApp() == pending.front else { return }
            guard let current, let before = pending.beforeIsOn else { continue }
            if current != before {
                recordStepWithAppTransition(
                    .turnSwitch(name: pending.name, on: current),
                    bundleID: pending.front.app.bundleID.value,
                    appName: pending.front.app.name,
                    on: mac
                )
                return
            }
        }
    }

    func ensureVerifiedTypingField(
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

    func recordStepWithAppTransition(
        _ kind: SkillDemonstrationEvent.Kind,
        bundleID: String,
        appName: String,
        typingSessionID: UUID? = nil,
        on mac: HostSessionController
    ) {
        if lastBundleID != bundleID, SkillRecorderSession.isRecordable(kind) {
            guard session.eventCount + 2 <= SkillRecorderSession.maxSteps else { return }
            _ = recordDemonstrationEvent(
                SkillDemonstrationEvent(appBundleID: bundleID, appName: appName, kind: .openApp, isHardwareInput: true),
                on: mac
            )
            guard isRecording else { return }
        }
        _ = recordDemonstrationEvent(
            SkillDemonstrationEvent(
                appBundleID: bundleID,
                appName: appName,
                kind: kind,
                isHardwareInput: true,
                isIncremental: typingSessionID != nil,
                typingSessionID: typingSessionID
            ),
            on: mac
        )
    }

    func isInsideAskPanel(_ cgPoint: CGPoint, on mac: HostSessionController) -> Bool {
        guard let panelFrame = mac.ask.services.panel.window?.frame,
              let primaryHeight = NSScreen.screens.first?.frame.maxY
        else { return false }
        let appKitPoint = NSPoint(x: cgPoint.x, y: primaryHeight - cgPoint.y)
        return panelFrame.contains(appKitPoint)
    }

    static func hitControl(at point: CGPoint, in look: ScreenLook) -> ScreenControl? {
        let matches = look.locatedControls.filter { control in
            !control.isInWebPage && !control.isMadeByPage && look.frame(of: control)?.contains(point) == true
        }
        return matches.min { lhs, rhs in
            let leftArea = look.frame(of: lhs).map { $0.width * $0.height } ?? .greatestFiniteMagnitude
            let rightArea = look.frame(of: rhs).map { $0.width * $0.height } ?? .greatestFiniteMagnitude
            return leftArea < rightArea
        }
    }

    static func printableCharacters(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let valid = raw.unicodeScalars.allSatisfy {
            $0.properties.generalCategory != .control && !$0.properties.isBidiControl && $0.value >= 0x20
        }
        return valid ? raw : nil
    }
}
