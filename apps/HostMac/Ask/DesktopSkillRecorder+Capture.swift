import AccessibilityReader
import AppKit
import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation

extension DesktopSkillRecorder {
    enum HardwareInput {
        case mouseDown(source: Int64, point: CGPoint)
        case mouseUp(source: Int64, point: CGPoint)
        case keyDown(source: Int64, keyCode: UInt16, characters: String?, modifiers: KeyModifiers)
        case scroll(source: Int64, down: Bool, timestamp: ContinuousClock.Instant = .now)

        static func keyDown(
            source: Int64,
            keyCode: UInt16,
            characters: String?,
            hasShortcutModifiers: Bool
        ) -> Self {
            .keyDown(
                source: source,
                keyCode: keyCode,
                characters: characters,
                modifiers: hasShortcutModifiers ? [.shortcut] : []
            )
        }
    }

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
        guard mac.frontmostAppObserver.frontApp() == front else {
            flushTypingBuffer(on: mac)
            activeTypingTarget = nil
            return
        }
        if look.reading.isQuestion {
            guard let cap = captured, !cap.name.isEmpty, cap.kind != .field,
                  look.control(withElement: cap.element) == nil else {
                flushTypingBuffer(on: mac)
                activeTypingTarget = nil
                return
            }
            let box = CGRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48)
            applyClickedTarget(
                .init(element: cap.element, kind: cap.kind, name: cap.name, frame: box, isOn: cap.isOn),
                front: front,
                on: mac
            )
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

    func recordHardwareScroll(
        source: Int64,
        down: Bool,
        front expectedFront: FrontApp? = nil,
        timestamp: ContinuousClock.Instant = .now,
        on mac: HostSessionController
    ) {
        guard isRecording else { return }
        guard source == 0 else { return noteSyntheticInput() }
        guard canRecord(on: mac) else { return abortForSecurityBoundary(on: mac) }
        flushTypingBuffer(on: mac)
        activeTypingTarget = nil
        guard let front = expectedFront ?? mac.frontmostAppObserver.frontApp() else { return }
        guard front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
            return handleRejectedProtected(on: mac)
        }
        recordStepWithAppTransition(
            .scroll(down: down),
            in: StepApp(bundleID: front.app.bundleID.value, name: front.app.name),
            timestamp: timestamp,
            on: mac
        )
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

    func recordStepWithAppTransition(
        _ kind: SkillDemonstrationEvent.Kind,
        in app: StepApp,
        typingSession: (id: UUID, incremental: Bool)? = nil,
        timestamp: ContinuousClock.Instant = .now,
        on mac: HostSessionController
    ) {
        if lastBundleID != app.bundleID, SkillRecorderSession.isRecordable(kind) {
            guard session.eventCount + 2 <= SkillRecorderSession.maxSteps else { return }
            _ = recordDemonstrationEvent(
                SkillDemonstrationEvent(
                    appBundleID: app.bundleID,
                    appName: app.name,
                    kind: .openApp,
                    isHardwareInput: true,
                    timestamp: timestamp
                ),
                on: mac
            )
            guard isRecording else { return }
        }
        _ = recordDemonstrationEvent(
            SkillDemonstrationEvent(
                appBundleID: app.bundleID,
                appName: app.name,
                kind: kind,
                isHardwareInput: true,
                isIncremental: typingSession?.incremental ?? false,
                typingSessionID: typingSession?.id,
                timestamp: timestamp
            ),
            on: mac
        )
    }
}

private extension DesktopSkillRecorder {
    func validateMouseDownForEnqueue(
        source: Int64,
        point: CGPoint,
        on mac: HostSessionController
    ) -> QueuedInput? {
        guard source == 0 else {
            noteSyntheticInput()
            return nil
        }
        if isInsideAskPanel(point, on: mac) { return nil }
        guard let front = mac.frontmostAppObserver.frontApp() else { return nil }
        guard front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
            return .rejectedProtected
        }
        return switch mac.accessibilityReader.immediateClickCheck(at: point, in: front) {
        case let .target(target): .mouseDown(front: front, point: point, target: target)
        case .unavailable: .mouseDown(front: front, point: point, target: nil)
        case .rejected: nil
        }
    }

    func validateForEnqueue(_ input: HardwareInput, on mac: HostSessionController) -> QueuedInput? {
        switch input {
        case let .mouseDown(source, point):
            return validateMouseDownForEnqueue(source: source, point: point, on: mac)
        case let .mouseUp(source, point):
            guard source == 0, let front = mac.frontmostAppObserver.frontApp(), front.canAsk,
                  mac.ask.services.preferences.permits(front.app.bundleID.value) else { return nil }
            return .mouseUp(front: front, point: point)
        case let .scroll(source, down, timestamp):
            guard source == 0 else {
                noteSyntheticInput()
                return nil
            }
            guard let front = mac.frontmostAppObserver.frontApp() else { return nil }
            guard front.canAsk, mac.ask.services.preferences.permits(front.app.bundleID.value) else {
                return .rejectedProtected
            }
            return .scroll(front: front, down: down, timestamp: timestamp)
        case let .keyDown(source, keyCode, characters, modifiers):
            return validateKeyForEnqueue(
                source: source,
                keyCode: keyCode,
                characters: characters,
                modifiers: modifiers,
                on: mac
            )
        }
    }

    func processQueuedInput(_ queued: QueuedInput, on mac: HostSessionController) async {
        switch queued {
        case let .mouseDown(front, point, target):
            await recordHardwareMouseDown(source: 0, at: point, front: front, captured: target, on: mac)
        case let .mouseUp(front, point):
            await recordHardwareMouseUp(source: 0, at: point, front: front, on: mac)
        case let .keyDown(key):
            await recordHardwareKey(key, on: mac)
        case let .scroll(front, down, timestamp):
            recordHardwareScroll(source: 0, down: down, front: front, timestamp: timestamp, on: mac)
        case .rejectedProtected:
            handleRejectedProtected(on: mac)
        case .rejectedSecure:
            typingBuffer = ""
            activeTypingTarget = nil
            session.recordSkippedSecure()
            refreshRecordingState()
        }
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
                    name: cap.name.isEmpty ? live.name : cap.name,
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
            } else {
                typingLine.selectedAll = false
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
            in: StepApp(bundleID: front.app.bundleID.value, name: front.app.name),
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
                    in: StepApp(bundleID: pending.front.app.bundleID.value, name: pending.front.app.name),
                    on: mac
                )
                return
            }
        }
    }

    func isInsideAskPanel(_ cgPoint: CGPoint, on mac: HostSessionController) -> Bool {
        guard let panelFrame = mac.ask.services.panel.window?.frame,
              let primaryHeight = NSScreen.screens.first?.frame.maxY
        else { return false }
        return panelFrame.contains(NSPoint(x: cgPoint.x, y: primaryHeight - cgPoint.y))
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
}

extension DesktopAsk {
    func toggleWatchAndLearn(on mac: HostSessionController, hand: DesktopHand) {
        guard hand.source != .program else {
            talk.notice = .notByHand
            return
        }
        if talk.recorder.isRecording {
            Task {
                _ = await talk.recorder.finishForReview(named: "", on: mac)
                mac.ask.services.panel.show(mac)
            }
        } else if talk.recorder.isReviewing {
            mac.ask.services.panel.show(mac)
        } else if talk.recorder.start(on: mac) {
            mac.ask.services.panel.show(mac)
        }
    }

    func handleWatchLearn(_ text: String, on mac: HostSessionController, trusted: Bool) async -> Bool {
        let origin: DesktopTalk.WatchLearnOrigin = talk.isFromVoice
            ? .voice(verified: talk.isSpeakerVerified, trusted: trusted)
            : talk.isHeardByPhone ? .phone : .typed(trusted: trusted)
        return await handleWatchLearnCommand(text, on: mac, origin: origin)
    }

    private func rejectWatchLearn(_ origin: DesktopTalk.WatchLearnOrigin) -> Bool {
        talk.notice = switch origin {
        case .phone: .missed("Some of these words came from a phone. Press ⌃⌥W to record a skill.")
        case .typed(trusted: false): .notByHand
        case .typed(trusted: true), .voice: .approveByHand
        }
        words = ""
        return true
    }

    private func handleNonCommandWatchLearn(
        _ text: String, origin: DesktopTalk.WatchLearnOrigin, allowed: Bool
    ) -> Bool {
        if talk.recorder.isRecording, AskFinder.isHalting(text) {
            guard allowed else { return rejectWatchLearn(origin) }
            talk.recorder.cancel()
            talk.notice = .missed("Skill recording discarded.")
            words = ""
            return true
        }
        if talk.recorder.isReviewing, Self.isConsent(text) || text.lowercased().contains("save skill") {
            return rejectWatchLearn(origin)
        }
        return talk.recorder.isRecording
    }

    func handleWatchLearnCommand(
        _ text: String,
        on mac: HostSessionController,
        origin: DesktopTalk.WatchLearnOrigin = .typed(trusted: true)
    ) async -> Bool {
        let allowed = origin.permits(voiceprintEnabled: mac.ask.services.voiceprint.isEnabled)
        guard let command = WatchLearnCommand.parse(text) else {
            return handleNonCommandWatchLearn(text, origin: origin, allowed: allowed)
        }
        guard allowed else { return rejectWatchLearn(origin) }
        words = ""
        switch command {
        case .start:
            if !talk.recorder.isRecording {
                if talk.recorder.isReviewing { talk.recorder.cancel() }
                if talk.recorder.start(on: mac) { mac.ask.services.panel.show(mac) }
            }
            return true
        case let .finish(name):
            guard talk.recorder.isRecording else {
                talk.notice = .missed("Vetro isn’t currently recording a skill.")
                return true
            }
            if await talk.recorder.finishForReview(named: name, on: mac) {
                mac.ask.services.panel.show(mac)
            }
            return true
        case .cancel:
            if talk.recorder.isActive {
                talk.recorder.cancel()
                talk.notice = .missed("Skill recording discarded.")
            }
            return true
        }
    }
}
