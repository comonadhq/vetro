import AccessibilityReader
import AskEngine
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

extension HostSessionController {
    private static let askWatchInterval = Duration.milliseconds(250)

    func turnAsk(_ isOn: Bool) {
        ask.services.settings.turn(isOn)
        ask.isOn = isOn
        ask.services.assistant.setActive(isOn)
        ask.services.shortcut.update(on: self)
        if !isOn {
            ask.services.preferences.speech.language.cancel()
            ask.services.link.disconnect()
            interruptAsk(.turnedOff)
        }
        tellThePhoneIfAskIsOn()
    }

    func chooseAskProvider(_ provider: AskProvider) {
        guard provider != ask.services.assistant.provider else { return }
        interruptAsk(.stopped)
        ask.services.assistant.select(provider)
    }

    func showAskTargetsOnly(_ showOnly: Bool) {
        interruptAsk(.stopped)
        ask.services.assistant.setShowOnly(showOnly)
    }

    func interruptAsk(_ end: AskEnd) {
        ask.services.desktop.cancel(end)
        productivity.pointQuestionGeneration &+= 1
        productivity.clientTouchAnchor = nil
        Task { await accessibilityReader.invalidateScreenCache() }
        if end == .turnedOff || end == .otherRequestOpen || {
            if case .blocked = end { true } else { false }
        }() {
            ask.services.desktop.talk.forgetAll()
        }
        guard let task = ask.task else { return }
        task.stopPress(for: end)
        guard let sessionID = activeSessionID, let host = sessionArbiter else { return }
        Task {
            guard ask.task === task else { return }
            await stopAsk(end, sessionID: sessionID, on: host)
        }
    }

    func handleAskControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        guard case let .askRequest(id, request) = message else {
            return false
        }
        let run = AskRun(id: id, sessionID: sessionID, host: host)
        if case let .start(text) = request {
            await startAsk(text, run)
            return true
        }
        if case let .locate(text) = request {
            await startAsk(text, run, guidance: true)
            return true
        }
        guard ask.task?.state.id == id else {
            return true
        }
        ask.task?.state.noteSign(at: approvalDesk.monotonicNow())
        switch request {
        case .start, .locate, .alive:
            break
        case .stop:
            await stopAsk(.stopped, sessionID: sessionID, on: host)
        case let .choose(index):
            if let choice = ask.task?.state.takeChoice(Int(index)) {
                continueAsk(run) { finder, words, reading in
                    finder.finish(words, with: choice.control, method: choice.method, in: reading)
                }
            }
        case let .text(text):
            if let field = ask.task?.state.takeTextField() {
                continueAsk(run) { _, _, _ in
                    .step(field.control, .type(text), field.method)
                }
            }
        }
        return true
    }

    func stopAsk(_ end: AskEnd, sessionID: UUID, on host: HostSessionArbiter) async {
        guard let task = ask.task, task.isActing else {
            await endAsk(end, sessionID: sessionID, on: host)
            return
        }
        task.stopPress(for: end)
    }

    private func endAsk(_ end: AskEnd, sessionID: UUID, on host: HostSessionArbiter) async {
        if let id = ask.task?.state.id {
            await endAsk(end, AskRun(id: id, sessionID: sessionID, host: host))
        }
    }

    private func endAsk(_ end: AskEnd, _ run: AskRun) async {
        guard let task = ask.task, task.state.id == run.id else {
            return
        }
        task.stop.set()
        ask.task = nil
        task.watch?.cancel()
        task.work?.cancel()
        if case .forYourFinger = end {
            await sendNamedState(.ended(end), run)
        } else {
            await sendControl(.askState(id: run.id, .ended(end)), sessionID: run.sessionID, on: run.host)
        }
    }

    private func startAsk(_ text: AskText, _ run: AskRun, guidance: Bool = false) async {
        await endAsk(.stopped, sessionID: run.sessionID, on: run.host)
        ask.task = HostAskTask(state: AskTask(id: run.id, request: text.value, at: approvalDesk.monotonicNow()))
        ask.task?.isGuidance = guidance
        guard ask.isOn else {
            await endAsk(.turnedOff, run)
            return
        }
        if let block = currentInputBlock {
            await endAsk(.blocked(block), run)
            return
        }
        await sendAskState(.looking, run)
        ask.task?.watch = Task { [weak self] in
            await self?.watchAsk(run)
        }
        ask.task?.work = Task { [weak self] in
            await self?.lookForStep(run)
        }
    }

    private func watchAsk(_ run: AskRun) async {
        let revision = await inputEngine.shownPicture?.revision
        while ask.task?.state.id == run.id {
            let isSamePicture = await inputEngine.shownPicture?.revision == revision
            if let end = reasonToEnd(run, isSamePicture: isSamePicture) {
                guard ask.task?.isActing == true else {
                    await endAsk(end, run)
                    return
                }
                if end != .changed {
                    await stopAsk(end, sessionID: run.sessionID, on: run.host)
                }
            }
            try? await Task.sleep(for: Self.askWatchInterval)
        }
    }

    private func reasonToEnd(_ run: AskRun, isSamePicture: Bool) -> AskEnd? {
        if let block = currentInputBlock {
            return .blocked(block)
        }
        if activeSessionID != run.sessionID || ask.task?.state.isSilent(at: approvalDesk.monotonicNow()) == true {
            return .lost
        }
        return isSamePicture ? nil : .changed
    }

    private func lookForStep(_ run: AskRun) async {
        guard let task = ask.task, task.state.id == run.id, !task.stop.isSet else { return }
        guard let front = frontmostAppObserver.frontApp() else {
            await endAsk(.noWindow, run)
            return
        }
        guard ask.services.preferences.permits(front.app.bundleID.value) else {
            await endAsk(.protectedApp, run)
            return
        }
        if ask.services.preferences.guideOnly(front.app.bundleID.value) { task.isGuidance = true }
        let answer = await accessibilityReader.readScreen(
            front, includeUnnamedButtons: ask.services.assistant.readsButtons
        )
        guard await canUseLook(task, front: front, run: run) else { return }
        switch answer {
        case let .refused(end):
            await endAsk(end, run)
        case let .read(look):
            task.look = look
            let words = task.state.request
            let revision = await inputEngine.shownPicture?.revision
            let finding = await findRemoteStep(
                words: words, in: look, front: front, sessionID: run.sessionID, surfaceRevision: revision
            )
            guard await canUseLook(task, front: front, run: run) else { return }
            switch finding {
            case .nothing, .modelNotReady, .modelRefused:
                if let target = await readButton(named: words, in: look, front: front, run: run) {
                    await endAsk(.forYourFinger(target, isFoundByAI: true), run)
                } else {
                    await take(finding, run)
                }
            case let .step(control, _, .model), let .needsText(control, .model):
                await take(.choose([control], .model), run)
            default:
                await take(finding, run)
            }
        }
    }

    private func canUseLook(_ task: HostAskTask, front: FrontApp, run: AskRun) async -> Bool {
        guard ask.task === task, !task.stop.isSet, !Task.isCancelled else { return false }
        if let end = reasonToEnd(run, isSamePicture: frontmostAppObserver.frontApp() == front) {
            await endAsk(end, run)
            return false
        }
        return true
    }

    private func continueAsk(
        _ run: AskRun,
        finding: @escaping @MainActor (AskFinder, String, ScreenReading) -> AskFinding
    ) {
        ask.task?.work = Task { [weak self] in
            guard let self, let task = self.ask.task, let look = task.look else {
                return
            }
            let next = finding(AskFinder(model: self.ask.services.model), task.state.request, look.reading)
            await self.take(next, run)
        }
    }

    private func take(_ finding: AskFinding, _ run: AskRun) async {
        guard let task = ask.task, task.state.id == run.id, !task.stop.isSet else { return }
        if task.isGuidance || ask.services.assistant.showOnly {
            switch finding {
            case let .alreadySet(control) where task.isGuidance:
                return await take(.finger(control, .exactName), run)
            case let .step(control, _, method), let .needsText(control, method):
                return await take(.finger(control, method), run)
            default: break
            }
        }
        switch finding {
        case let .step(control, action, method):
            await propose(action, on: control, foundBy: method, run)
        case let .choose(controls, method):
            await offer(controls, foundBy: method, run)
        case let .needsText(control, method):
            guard let target = await askTarget(control) else {
                return await endAsk(.notInPicture, run)
            }
            ask.task?.state.wait(for: .text(control, method))
            await sendAskState(.needsText(target), run)
        case let .finger(control, method):
            let target = await askTarget(control)
            await endAsk(target.map { .forYourFinger($0, isFoundByAI: method == .model) } ?? .notInPicture, run)
        case .alreadySet, .nothing, .unclear, .stop, .modelNotReady, .modelRefused:
            await endAsk(finding.plainEnd, run)
        }
    }

    private func offer(
        _ controls: [ScreenControl],
        foundBy method: AskMethod,
        _ run: AskRun
    ) async {
        var shown: [ScreenControl] = []
        var targets: [AskTarget] = []
        for control in controls {
            if let target = await askTarget(control) {
                shown.append(control)
                targets.append(target)
            }
        }
        guard !targets.isEmpty, ask.task?.state.id == run.id else {
            await endAsk(.notInPicture, run)
            return
        }
        ask.task?.state.wait(for: .choice(shown, method))
        await sendAskState(.choose(targets), run)
    }

    private func propose(
        _ action: AskAction,
        on control: ScreenControl,
        foundBy method: AskMethod,
        _ run: AskRun
    ) async {
        guard let look = ask.task?.look, let stop = ask.task?.stop, let picture = await inputEngine.shownPicture,
              let target = await askTarget(control)
        else {
            await endAsk(.notInPicture, run)
            return
        }
        guard let step = try? AskStep(
            app: look.reading.app.name,
            target: target,
            action: action,
            isFoundByAI: method == .model
        ) else {
            await endAsk(.failed, run)
            return
        }
        if case let .refused(end) = await accessibilityReader.prepare(step, on: control, of: look) {
            await endAsk(end, run)
            return
        }
        guard ask.task?.state.id == run.id, !stop.isSet, !ask.services.assistant.showOnly else { return }
        await sendAskState(.proposed, run)
        guard !stop.isSet else { return }
        var result = AskEnd.stopped
        let outcome = await askPhone(.askStep(step)) { isInTime in
            let approved = ApprovedAsk(step: step, control: control, look: look, picture: picture, isInTime: isInTime)
            result = await self.act(approved, stop, run)
            return result == .stopped && !isInTime() ? .expired : result.approvalEnd
        }
        let end = outcome.askEnd(after: result)
        let wanted = ask.task?.wantedEnd ?? currentInputBlock.map(AskEnd.blocked)
        await endAsk(end == .stopped ? wanted ?? end : end, run)
    }

    private func act(_ approved: ApprovedAsk, _ stop: StopMark, _ run: AskRun) async -> AskEnd {
        guard !stop.isSet, ask.isOn, !ask.services.assistant.showOnly, ask.task?.state.id == run.id else {
            return .stopped
        }
        let identifier = approved.look.reading.app.bundleID.value
        guard ask.services.preferences.permits(identifier), !ask.services.preferences.guideOnly(identifier) else {
            return .protectedApp
        }
        ask.task?.isActing = true
        let (step, control, look) = (approved.step, approved.control, approved.look)
        guard case let .ready(press) = await accessibilityReader.prepare(step, on: control, of: look) else {
            return .changed
        }
        guard let phase = await acceptedInputPhase(sessionID: run.sessionID, on: run.host) else {
            return currentInputBlock.map(AskEnd.blocked) ?? .failed
        }
        let (picture, live) = (approved.picture, makeLiveMenuSendAuthorization())
        let isStillRight: @Sendable () -> Bool = { !stop.isSet && live.isAuthorized() && approved.isInTime() }
        let end: AskEnd
        do {
            end = try await inputEngine.performWhenInputAllowed(
                surfaceRevision: picture.revision,
                sessionID: run.sessionID,
                sessionPhase: phase,
                unless: {
                    guard let center = press.center, picture.shows(x: center.x, y: center.y) else {
                        return .notInPicture
                    }
                    return press.refusal(while: isStillRight) ?? (isStillRight() ? nil : .stopped)
                },
                press.perform
            )
        } catch {
            await recover(from: error, sessionID: run.sessionID, on: run.host)
            end = (currentInputBlock ?? error.blockReason).map(AskEnd.blocked) ?? .changed
        }
        await tellThePhoneOfALift(sessionID: run.sessionID, on: run.host)
        await accessibilityReader.invalidateScreenCache()
        if end == .done || end == .unconfirmed {
            await captureCoordinator.advanceFrameFence()
        }
        return await press.confirmSwitch(end, while: isStillRight)
    }

    private func askTarget(_ control: ScreenControl) async -> AskTarget? {
        guard let picture = await inputEngine.shownPicture,
              let frame = ask.task?.look?.frame(of: control),
              let place = picture.frame(
                  x: frame.minX,
                  y: frame.minY,
                  width: frame.width,
                  height: frame.height
              )
        else {
            return nil
        }
        return try? AskTarget(
            name: control.name,
            kind: control.kind,
            frame: place,
            isInWebPage: control.isInWebPage
        )
    }

    private func sendAskState(_ state: AskState, _ run: AskRun) async {
        if ask.task?.state.id == run.id {
            await sendNamedState(state, run)
        }
    }

    private func sendNamedState(_ state: AskState, _ run: AskRun) async {
        await sendOnAnOpenMac(
            .askState(id: run.id, state),
            or: .askState(id: run.id, .ended(.blocked(currentInputBlock ?? .passwordField))),
            sessionID: run.sessionID,
            on: run.host
        )
    }

    @discardableResult
    func sendOnAnOpenMac(
        _ message: ControlMessage,
        or quiet: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        guard let full = controlFrame(message), let fallback = controlFrame(quiet) else {
            return false
        }
        let wentOutInFull = try? await host.sendSelectedFrame(
            primary: full,
            fallback: fallback,
            forSession: sessionID,
            authorization: makeLiveMenuSendAuthorization()
        )
        return wentOutInFull == true
    }

    private func controlFrame(_ message: ControlMessage) -> WireFrame? {
        guard let payload = try? message.encode() else {
            return nil
        }
        return try? WireFrame(channel: .control, payload: payload)
    }
}

private struct ApprovedAsk {
    let step: AskStep
    let control: ScreenControl
    let look: ScreenLook
    let picture: ShownPicture
    let isInTime: HostApprovalDesk.IsInTime
}

struct AskRun {
    let id: UUID
    let sessionID: UUID
    let host: HostSessionArbiter
}

extension AskFinding {
    var plainEnd: AskEnd {
        switch self {
        case .alreadySet: .alreadySet
        case .unclear: .unclear
        case .stop: .stopped
        case .modelRefused: .modelRefused
        case .modelNotReady(.notOnThisMac): .modelNotOnThisMac
        case .modelNotReady(.turnedOff): .modelTurnedOff
        case .modelNotReady(.otherLanguage): .otherLanguage
        case .modelNotReady: .modelNotReady
        case .nothing, .step, .choose, .needsText, .finger: .nothingFound
        }
    }
}

private extension AskEnd {
    var approvalEnd: ApprovalEnd {
        switch self {
        case .done: .done
        case .changed, .notInPicture: .changed
        case .stopped: .withdrawn
        default: .failed
        }
    }
}

private extension ApprovalOutcome {
    func askEnd(after result: AskEnd) -> AskEnd {
        switch self {
        case .ended(.done), .ended(.changed), .ended(.failed): result
        case .ended(.denied): .denied
        case .ended(.expired), .ended(.withdrawn): .stopped
        case .notAsked(.refused(.busy)): .otherRequestOpen
        case .notAsked: .failed
        }
    }
}

extension InputEvent {
    var isOnlyAMove: Bool {
        switch self {
        case .pointerMove, .device(.pencil(.hover)), .device(.pencil(.leave)), .device(.gameMouse(.turn)): true
        case .pointerButton, .key, .scroll, .systemAction, .dictatedText, .contentZoom, .typedText, .device: false
        }
    }
}
