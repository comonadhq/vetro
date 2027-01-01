import CoreProtocol
import Foundation
import SwiftUI

struct ClientAsk {
    var id: UUID?
    var request = ""
    var isGuidance = false
    var remaining: ArraySlice<AskText> = []
    var context: AskContext?
    var approvedID: UUID?
    var didFinishApproval = false

    var nextStep: AskText? {
        guard state == .ended(.alreadySet) || (state == .ended(.done) && didFinishApproval) else { return nil }
        return remaining.first
    }

    var attempt = 0
    var macName = ""
    var state: AskState?
    var checkedAt: ContinuousClock.Instant?
    var isPanelOpen = false
    var problem: LocalizedStringResource?
    var typed = ""
    var signTask: Task<Void, Never>?
    var checkTask: Task<Void, Never>?
    var isCheckingPerson = false
    var pictureRevision: UInt64?
    var isStepApproved = false
    var rest = TapRest()

    var isRunning: Bool {
        guard id != nil else {
            return false
        }
        if case .ended = state { return false }
        return true
    }

    var textTarget: AskTarget? {
        if case let .needsText(target) = state { target } else { nil }
    }

    var isTypedTooLong: Bool {
        typed.utf8.count > AskWireLimits.maxTypedBytes
    }

    var fingerStep: (target: AskTarget, isFoundByAI: Bool)? {
        if case let .ended(.forYourFinger(target, isFoundByAI)) = state { (target, isFoundByAI) } else { nil }
    }

    var choices: [AskTarget] {
        if case let .choose(targets) = state { targets } else { [] }
    }

    var needsPanel: Bool {
        textTarget != nil || !choices.isEmpty
    }
}

extension WorkspaceStore {
    private static let askSignInterval = Duration.milliseconds(500)
    private static let longestAskCheck = Duration.seconds(120)
    private static let macNotReady: LocalizedStringResource =
        "Ask did not start, because the Mac was not ready. Try again."

    var canAsk: Bool {
        negotiatedProtocolFeatures?.contains(.ask) == true && isEffectiveInputEnabled
            && inputBlockReason == nil && !needsActionOnMac
    }

    var nameOfTheFrontApp: String? {
        guard !hidesWindowNames, let bundle = frontmostAppBundleID?.value else {
            return nil
        }
        let recent = activeConnectedHostPublicKeyHex.flatMap { firstScreen.windows[$0] }
        return recent?.all.first { $0.bundleID == bundle }?.appName
            ?? shownWindows.first { $0.window.bundleID == bundle }?.window.applicationName
    }

    var hasOpenAskWork: Bool {
        ask.isRunning || ask.checkTask != nil || ask.nextStep != nil
    }

    var visibleAsk: ClientAsk? {
        guard ask.id != nil || ask.problem != nil, !faceIDLockController.shouldBlockVideoFrames else {
            return nil
        }
        if ask.nextStep != nil, ask.context != askContext || !canAsk { return nil }
        let canTapStep = isEffectiveInputEnabled && blockOfThePointer == nil && !isAskPictureOld
        return ask.fingerStep == nil || canTapStep ? ask : nil
    }

    private var isAskPictureOld: Bool {
        ask.pictureRevision != displayFocusState.activeOutcome?.surfaceRevision
    }

    var touchesPicture: Bool {
        pictureTool != nil || screenSetup.routing(on: .picture) == .touchesPicture
    }

    var isAskPanelOpen: Bool {
        ask.isPanelOpen && ask.needsPanel && visibleAsk != nil
    }

    var askTargets: [AskTarget] {
        guard visibleAsk != nil, !isAskPictureOld else {
            return []
        }
        if let card = approvalCard, !card.phase.isOver, case let .askStep(step) = card.request.subject {
            return [step.target]
        }
        if let step = ask.fingerStep {
            return isFingerStepShown ? [step.target] : []
        }
        return isAskPanelOpen ? ask.textTarget.map { [$0] } ?? ask.choices : []
    }

    private var reasonForNoAsk: LocalizedStringResource? {
        if !canAsk {
            return Self.macNotReady
        }
        if isApprovalPromptOpen || macUnlockState.isInProgress || isCheckingWindowButton {
            return "Finish the open Face ID or Touch ID check first. Then ask again."
        }
        if case let .refused(state) = biometricDecisionForMacAction {
            return state.askRefusal
        }
        return nil
    }

    var supportsGuidance: Bool {
        negotiatedProtocolFeatures?.contains([.ask, .askGuidance]) == true
    }

    func startAsk(_ request: String, guidance: Bool = false) {
        guard ask.checkTask == nil, !request.allSatisfy(\.isWhitespace) else { return }
        do {
            let plan = try AskPlan(request)
            guard !guidance || (supportsGuidance && plan.steps.count == 1) else { return }
            startAskSteps(plan.steps[...], guidance: guidance)
        } catch {
            closeAsk()
            ask.attempt += 1
            ask.problem = error.message
        }
    }

    func startAskSteps(_ steps: ArraySlice<AskText>, guidance: Bool = false) {
        guard ask.checkTask == nil, let text = steps.first else { return }
        closeAsk()
        ask.attempt += 1
        if let reason = reasonForNoAsk {
            ask.problem = reason
            return
        }
        let context = askContext
        let macName = macDisplayName
        switch biometricDecisionForMacAction {
        case let .refused(state):
            ask.problem = state.askRefusal
            return
        case .proceedWithoutPrompt:
            startTrustedAskSteps(steps, text: text, guidance: guidance, context: context, macName: macName)
            return
        case .requireFreshPrompt:
            break
        }
        let hostPublicKeyHex = activeConnectedHostPublicKeyHex
        let binding = activePairingBiometricBinding
        ask.isCheckingPerson = true
        ask.checkTask = Task { @MainActor [weak self] in
            let reason = String(localized: "Let Vetro look at the screen of \(macName)")
            guard let outcome = await self?.macUnlockAuthenticator.checkPerson(
                      forHostPublicKeyHex: hostPublicKeyHex,
                      binding: binding,
                      reason: reason
                  ),
                  let self, !Task.isCancelled, self.activeSessionToken == context.session
            else {
                return
            }
            if outcome == .authenticated {
                await self.refreshVerifiedBiometricStateHashIfNeeded(forHostPublicKeyHex: hostPublicKeyHex)
            }
            let isOwner = outcome == .authenticated
                && self.pairingBiometrics == .same
                && self.faceIDLockController.lockGeneration == context.lock
            let isMacReady = self.canAsk && self.askContext == context
            self.endAskCheck(ownerApproved: isOwner)
            guard isOwner, isMacReady else {
                self.ask.problem = self.askCheckFailureMessage(isOwner: isOwner)
                return
            }
            self.ask.isGuidance = guidance
            self.ask.remaining = steps.dropFirst()
            self.ask.context = self.askContext
            await self.sendAskStart(text, macName: macName, checkedAt: .now)
        }
    }

    private func startTrustedAskSteps(
        _ steps: ArraySlice<AskText>,
        text: AskText,
        guidance: Bool,
        context: AskContext,
        macName: String
    ) {
        ask.isGuidance = guidance
        ask.remaining = steps.dropFirst()
        ask.context = context
        ask.checkTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.activeSessionToken == context.session else {
                return
            }
            self.ask.checkTask = nil
            guard self.pairingBiometrics == .same else {
                self.ask.problem = self.askCheckFailureMessage(isOwner: false)
                return
            }
            guard self.canAsk, self.askContext == context else {
                self.ask.problem = Self.macNotReady
                return
            }
            await self.sendAskStart(text, macName: macName, checkedAt: nil)
        }
    }

    private func askCheckFailureMessage(isOwner: Bool) -> LocalizedStringResource {
        if isOwner {
            return Self.macNotReady
        }
        if case let .refused(state) = biometricDecisionForMacAction, let refusal = state.askRefusal {
            return refusal
        }
        return "Ask did not start, because the check did not finish."
    }

    func chooseAskTarget(_ index: Int) async {
        guard isAskPanelOpen, ask.rest.isOver(), ask.choices.indices.contains(index),
              let choice = UInt8(exactly: index) else {
            return
        }
        ask.state = .looking
        await sendAsk(.choose(choice))
    }

    func sendAskTyped() async {
        guard isAskPanelOpen, case .needsText = ask.state, !ask.typed.isEmpty, !ask.isTypedTooLong else {
            return
        }
        let text = ask.typed
        ask.state = .looking
        ask.typed = ""
        await sendAsk(.text(text))
    }

    func stopAsk() async {
        if ask.isRunning {
            await sendAsk(.stop)
        } else if !ask.rest.isOver() {
            return
        }
        closeAsk()
    }

    func closeAsk() {
        ask.signTask?.cancel()
        if let check = ask.checkTask {
            check.cancel()
            endAskCheck(ownerApproved: false)
        }
        showAskPanel(false)
        ask = ClientAsk(attempt: ask.attempt)
    }

    func applyAskControl(_ message: ControlMessage) {
        guard case let .askState(id, state) = message, ask.id == id, ask.isRunning else {
            return
        }
        ask.state = state
        ask.pictureRevision = displayFocusState.activeOutcome?.surfaceRevision
        switch state {
        case .choose, .needsText:
            ask.rest.start()
            showAskPanel(true)
        case .looking, .proposed:
            showAskPanel(false)
        case let .ended(end):
            ask.rest.start()
            showAskPanel(false)
            if ask.nextStep == nil || ask.context != askContext {
                ask.remaining = []
                if end == .done || end == .denied || end == .stopped {
                    closeAsk()
                }
            }
        }
        if case .ended = state {
            ask.signTask?.cancel()
        }
    }

    func closeFingerStep(after events: [InputEvent]) {
        guard isFingerStepShown, events.contains(where: \.isClickEnd) else {
            return
        }
        closeAsk()
    }

    func openAskedStep(_ request: ApprovalRequest) {
        if case .askStep = request.subject, ask.isRunning {
            openApproval(request.id, closingPages: true)
        }
    }

    func isAskCheckFresh(for request: ApprovalRequest) -> Bool {
        guard case .askStep = request.subject, ask.isRunning, let checkedAt = ask.checkedAt else {
            return false
        }
        return .now - checkedAt < Self.longestAskCheck
    }

    func handleConnectionStateDidSet(wasConnected: Bool) {
        pauseMicrophoneIfHidden()
        if !connectionState.isConnected {
            voiceRemote.forget()
        } else if !connectionState.isHostInputEnabled {
            voiceRemote.closeMicrophone()
        }
        refreshConnectionActivity()
        if wasConnected != connectionState.isConnected {
            let event: SessionEvent = connectionState.isConnected ? .connected : .disconnected
            history.record(event, of: activeConnectedHostPublicKeyHex)
        }
    }

    func endAskOfSession() {
        voiceRemote.forget()
        discardLaterSteps()
        if let check = ask.checkTask {
            check.cancel()
            endAskCheck(ownerApproved: false)
            ask.problem = Self.macNotReady
            return
        }
        guard ask.fingerStep == nil else {
            closeAsk()
            return
        }
        guard ask.isRunning else {
            return
        }
        ask.signTask?.cancel()
        ask.state = .ended(.lost)
        ask.rest.start()
        showAskPanel(false)
    }

    func cancelPendingAskCheck() {
        guard let check = ask.checkTask else {
            return
        }
        check.cancel()
        endAskCheck(ownerApproved: false)
    }

    private func endAskCheck(ownerApproved: Bool) {
        ask.checkTask = nil
        ask.isCheckingPerson = false
        endBiometricPrompt(ownerApproved: ownerApproved)
    }

    private func sendAskStart(_ text: AskText, macName: String, checkedAt: ContinuousClock.Instant?) async {
        let id = UUID()
        ask.id = id
        ask.request = text.value
        ask.macName = macName
        ask.state = .looking
        ask.checkedAt = checkedAt
        ask.signTask = Task { @MainActor [weak self] in
            while await (try? Task.sleep(for: Self.askSignInterval)) != nil {
                guard let self, self.ask.id == id, self.ask.isRunning else {
                    return
                }
                await self.sendAsk(.alive)
            }
        }
        await sendAsk(ask.isGuidance ? .locate(text) : .start(text))
    }

    private func sendAsk(_ request: AskRequest) async {
        if let id = ask.id {
            await sendControlMessage(.askRequest(id: id, request))
        }
    }

    private func showAskPanel(_ isOpen: Bool) {
        guard ask.isPanelOpen != isOpen else {
            return
        }
        if isOpen {
            finishPhoneText()
        }
        ask.isPanelOpen = isOpen
        enqueueReconcileWorkspaceFocus(pauseReason: .modalPresented)
    }
}

private extension InputEvent {
    var isClickEnd: Bool {
        switch self {
        case .pointerButton(.left, isDown: false, _, _), .device(.pencil(.up)),
             .device(.gameMouse(.button(.left, isDown: false))):
            true
        default:
            false
        }
    }
}

private extension PairingBiometrics {
    var askRefusal: LocalizedStringResource? {
        switch self {
        case .same, .needsTokenVerification:
            nil
        case .changed:
            "Pair this Mac again to use Ask. Vetro needs the Face ID or Touch ID of that pairing."
        case .unavailable, .neverSaved:
            "Face ID or Touch ID does not work now. Unlock this device with its passcode, or look in the Settings app."
        }
    }
}
