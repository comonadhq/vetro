import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func startMacPromptWatcher(expectedEpoch: UInt64) {
        stopMacPromptWatcher()
        macPromptWatchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isHosting, self.hostingEpoch == expectedEpoch else {
                    return
                }
                self.pollMacPromptForNotifications()
                try? await Task.sleep(for: self.macPromptPollInterval)
            }
        }
    }

    func stopMacPromptWatcher() {
        macPromptWatchTask?.cancel()
        macPromptWatchTask = nil
        cancelActiveMacPromptApproval()
        deliveredMacPromptWindow = nil
        alerts.activePasswordPromptAlert = nil
        backgroundMacPromptNews = MacPromptNews()
    }

    func pollMacPromptForNotifications() {
        guard isHosting else { return }
        guard !power.powerControlPort.isScreenLockedForInput() else {
            cancelActiveMacPromptApproval()
            deliveredMacPromptWindow = nil
            alerts.activePasswordPromptAlert = nil
            _ = backgroundMacPromptNews.take(nil, at: approvalDesk.monotonicNow())
            return
        }
        let open = macPromptFinder.openPrompt()
        if let activeWindow = activeMacPromptApprovalWindow, open?.window != activeWindow {
            cancelActiveMacPromptApproval()
        }
        if let activeAlert = alerts.activePasswordPromptAlert, open?.window != activeAlert.window {
            alerts.activePasswordPromptAlert = nil
        }
        guard let open else {
            deliveredMacPromptWindow = nil
            _ = backgroundMacPromptNews.take(nil, at: approvalDesk.monotonicNow())
            return
        }
        handleObservedMacPrompt(open)
    }

    func cancelActiveMacPromptApproval() {
        let hadActive = activeMacPromptApprovalWindow != nil
        activeMacPromptApprovalWindow = nil
        macPromptApprovalTask?.cancel()
        macPromptApprovalTask = nil
        if hadActive, approvalDesk.isAskingMacPrompt {
            approvalDesk.withdraw()
        }
    }

    func publishMacPromptIfChanged(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let features = await host.negotiatedFeatures(for: sessionID),
              isHosting, activeSessionID == sessionID
        else {
            return
        }
        let shown = power.powerControlPort.isScreenLockedForInput() ? nil : macPromptFinder.openPrompt()
        let open = surfaceState.macPromptNews.take(shown, at: approvalDesk.monotonicNow())
        if let activeAlert = alerts.activePasswordPromptAlert, open?.window != activeAlert.window {
            alerts.activePasswordPromptAlert = nil
        }
        let sameSentPrompt = open?.prompt == surfaceState.lastSentMacPrompt?.prompt
            && open?.window == surfaceState.lastSentMacPrompt?.window
            && open?.ownerPID == surfaceState.lastSentMacPrompt?.ownerPID
        guard !sameSentPrompt else {
            surfaceState.lastSentMacPrompt = open
            return
        }
        if surfaceState.lastSentPasswordFillState?.activeAlertID != nil, alerts.activePasswordPromptAlert == nil {
            await publishPasswordFillStateIfChanged(sessionID: sessionID, on: host)
        }
        surfaceState.lastSentMacPrompt = open
        updateMacHandoff()
        if features.contains(.macPrompts) {
            await sendControl(.macPrompt(open?.prompt.forPeer(with: features)), sessionID: sessionID, on: host)
        }
        await publishPasswordFillStateIfChanged(sessionID: sessionID, on: host)
        textFocusMayHaveChanged(sessionID: sessionID, on: host)
        if let open {
            handleObservedMacPrompt(open)
        } else {
            cancelActiveMacPromptApproval()
            deliveredMacPromptWindow = nil
        }
    }

    func updateMacHandoff() {
        let block = surfaceState.lastSentInputBlock
        let prompt = surfaceState.lastSentMacPrompt?.prompt
        let previous = surfaceState.handoff.id
        if let event = surfaceState.handoff.update(block: block, prompt: prompt) {
            history.record(event, of: activePeerPublicKey?.hexString, reference: surfaceState.handoff.id ?? previous)
        }
        if previous != surfaceState.handoff.id {
            productivity.clipboardEchoGuard.baseline(changeCount: hostPasteboard.changeCount)
            if surfaceState.handoff.id != nil {
                productivity.clipboardHandoffGeneration &+= 1
                stopHostClipboardImage(cancelIncoming: true)
            }
        }
    }

    private func canStartPromptNotification(for open: OpenMacPrompt) -> Bool {
        isHosting
            && isApprovalAllowed
            && open.window != activeMacPromptApprovalWindow
            && open.window != deliveredMacPromptWindow
            && !alerts.isWaiting
            && !approvalDesk.isAsking
            && !power.powerControlPort.isScreenLockedForInput()
    }

    private func handleObservedMacPrompt(_ open: OpenMacPrompt) {
        guard canStartPromptNotification(for: open) else { return }
        if open.supportsRemoteDialogAction {
            startRemoteDialogPrompt(for: open)
        } else if open.prompt.supportsBiometricPasswordFill, !activeSessionWelcomeSent, alerts.canSend {
            startDisconnectedPasswordPrompt(for: open)
        }
    }

    private func startRemoteDialogPrompt(for open: OpenMacPrompt) {
        guard activeSessionWelcomeSent || alerts.canSend,
              backgroundMacPromptNews.take(open, at: approvalDesk.monotonicNow()) == open,
              let inspected = macPromptInspector.inspect(open)
        else { return }
        activeMacPromptApprovalWindow = open.window
        macPromptApprovalTask?.cancel()
        macPromptApprovalTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeMacPromptApprovalWindow == open.window {
                    self.activeMacPromptApprovalWindow = nil
                }
            }
            let outcome = await self.askPhoneAnywhere(
                .macPrompt(inspected.approval),
                onDeny: { [weak self] isInTime in
                    guard let self else { return .withdrawn }
                    return await self.executeMacPromptDecision(.denied, inspected: inspected, isInTime: isInTime)
                },
                act: { [weak self] isInTime in
                    guard let self else { return .withdrawn }
                    return await self.executeMacPromptDecision(.approved, inspected: inspected, isInTime: isInTime)
                }
            )
            if !Task.isCancelled, Self.marksMacPromptDelivered(outcome) {
                self.deliveredMacPromptWindow = open.window
            }
        }
    }

    private func startDisconnectedPasswordPrompt(for open: OpenMacPrompt) {
        guard backgroundMacPromptNews.take(open, at: approvalDesk.monotonicNow()) == open else {
            return
        }
        activeMacPromptApprovalWindow = open.window
        macPromptApprovalTask?.cancel()
        macPromptApprovalTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeMacPromptApprovalWindow == open.window {
                    self.activeMacPromptApprovalWindow = nil
                }
            }
            if await self.alertPhoneForMacPrompt(window: open.window) {
                self.deliveredMacPromptWindow = open.window
            }
        }
    }

    private static func marksMacPromptDelivered(_ outcome: ApprovalOutcome) -> Bool {
        switch outcome {
        case .ended, .notAsked(.olderDevice), .notAsked(.tooManyAlerts):
            true
        case .notAsked(.noDevice), .notAsked(.alertNotSent), .notAsked(.nobodyConnected), .notAsked(.viewOnly),
             .notAsked(.refused):
            false
        }
    }

    @discardableResult
    private func executeMacPromptDecision(
        _ decision: ApprovalDecision,
        inspected: InspectedMacPrompt,
        isInTime: @escaping HostApprovalDesk.IsInTime
    ) async -> ApprovalEnd {
        let initialState = await liveMacPromptState(for: inspected.open, isInTime: isInTime)
        switch initialState {
        case .open:
            break
        case .closed:
            return .changed
        case let .stopped(end):
            return end
        }
        await inputEngine.releaseAllInputs(reason: .biometricUnlock)
        return await macPromptInspector.perform(decision, on: inspected) { [weak self] in
            guard let self else { return .stopped(.withdrawn) }
            return await self.liveMacPromptState(for: inspected.open, isInTime: isInTime)
        }
    }

    private func liveMacPromptState(
        for expected: OpenMacPrompt,
        isInTime: HostApprovalDesk.IsInTime
    ) async -> MacPromptLiveState {
        guard !Task.isCancelled else {
            return .stopped(.withdrawn)
        }
        guard isInTime() else {
            return .stopped(.expired)
        }
        guard isHosting,
              isApprovalAllowed,
              !approvalDesk.isWithdrawn,
              accessibilityChecker.isAccessibilityTrusted(),
              !power.powerControlPort.isScreenLockedForInput(),
              let peerPublicKey = activePeerPublicKey,
              await (try? peerStore.containsPeer(publicKey: peerPublicKey)) == true
        else {
            return .stopped(.withdrawn)
        }
        guard let current = macPromptFinder.openPrompt(),
              current.window == expected.window,
              current.ownerPID == expected.ownerPID
        else {
            return .closed
        }
        return .open(current)
    }
}
