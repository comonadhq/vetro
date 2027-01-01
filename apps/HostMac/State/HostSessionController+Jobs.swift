import AccessibilityReader
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

@MainActor
final class HostFollowedJob {
    let window: FollowedWindow
    var tracker: JobTracker
    var signs = JobSigns()
    var sent: JobState?
    var sendsAgain = false
    var answering: StopMark?
    var watch: Task<Void, Never>?
    var signing: Task<Void, Never>?

    init(window: FollowedWindow, tracker: JobTracker) {
        self.window = window
        self.tracker = tracker
    }
}

struct JobAnswerCall {
    let answer: JobAnswer
    let sessionID: UUID
    let host: HostSessionArbiter
}

extension HostSessionController {
    func handleJobControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        guard case let .jobRequest(request) = message else {
            return false
        }
        switch request {
        case let .follow(id):
            stopFollowing()
            productivity.wantedJobID = id
            productivity.jobStartWork.run { [weak self] in
                await self?.followFrontWindow(as: id, sessionID: sessionID, on: host)
            }
        case let .stop(id):
            if productivity.wantedJobID == id {
                stopFollowing()
            }
        case let .answer(answer):
            await takeJobAnswer(JobAnswerCall(answer: answer, sessionID: sessionID, host: host))
        }
        return true
    }

    private func takeJobAnswer(_ call: JobAnswerCall) async {
        guard !productivity.isJobAnswerPressing else {
            await send(.notReady, to: call)
            return
        }
        productivity.isJobAnswerPressing = !productivity.jobAnswerWork.isRunning
        productivity.jobAnswerWork.run { [weak self] in
            await self?.pressAndTell(call)
        }
    }

    private func pressAndTell(_ call: JobAnswerCall) async {
        productivity.isJobAnswerPressing = true
        let result = await answerDialog(call.answer, sessionID: call.sessionID, on: call.host)
        productivity.isJobAnswerPressing = false
        await send(result, to: call)
    }

    private func send(_ result: JobAnswerResult, to call: JobAnswerCall) async {
        let message = ControlMessage.jobAnswerResult(dialogID: call.answer.dialogID, result)
        await sendControl(message, sessionID: call.sessionID, on: call.host)
    }

    private func followFrontWindow(as id: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isWanted(id, sessionID: sessionID) else {
            return
        }
        let front = currentInputBlock == nil ? frontmostAppObserver.frontApp() : nil
        guard let front else {
            let end: JobEnd = currentInputBlock == nil ? .noWindow : .notAllowedNow
            await refuseToFollow(id, app: "", end, sessionID: sessionID, on: host)
            return
        }
        let found = await accessibilityReader.follow(front)
        guard isWanted(id, sessionID: sessionID) else {
            return
        }
        switch found {
        case let .refused(end):
            await refuseToFollow(id, app: front.app.name, end, sessionID: sessionID, on: host)
        case let .following(window, look):
            var tracker = JobTracker(id: id, app: front.app)
            tracker.take(look)
            productivity.job = HostFollowedJob(window: window, tracker: tracker)
            await sendJobState(sessionID: sessionID, on: host)
            productivity.job?.watch = Task { [weak self] in
                await self?.watchJob(id, sessionID: sessionID, on: host)
            }
            productivity.job?.signing = Task { [weak self] in
                await self?.signJob(id, sessionID: sessionID, on: host)
            }
        }
    }

    private func watchJob(_ id: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        while true {
            try? await Task.sleep(for: productivity.jobLookInterval)
            guard let job = productivity.job, isWatching(id, sessionID: sessionID) else {
                return
            }
            let sendsAgainAfterThisLook = job.sendsAgain
            let look = await accessibilityReader.look(at: job.window)
            guard isWatching(id, sessionID: sessionID) else {
                return
            }
            if job.tracker.take(look), sendsAgainAfterThisLook {
                job.sent = nil
                job.sendsAgain = false
            }
            await sendJobState(sessionID: sessionID, on: host)
            if productivity.job === job, job.tracker.isOver {
                stopFollowing()
            }
        }
    }

    private func signJob(_ id: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        while true {
            try? await Task.sleep(for: productivity.jobSignInterval)
            guard isWatching(id, sessionID: sessionID) else {
                return
            }
            await sendJobSign(sessionID: sessionID, on: host)
        }
    }

    private func sendJobSign(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let dialogID = productivity.job?.tracker.dialogID,
              let number = productivity.job?.signs.next(at: approvalDesk.monotonicNow())
        else {
            return
        }
        await sendControl(.jobSign(dialogID: dialogID, number: number), sessionID: sessionID, on: host)
    }

    private func isWanted(_ id: UUID, sessionID: UUID) -> Bool {
        activeSessionID == sessionID && productivity.wantedJobID == id
    }

    private func isWatching(_ id: UUID, sessionID: UUID) -> Bool {
        !Task.isCancelled && activeSessionID == sessionID && productivity.job?.tracker.id == id
    }

    func stopFollowing() {
        productivity.job?.answering?.set()
        productivity.job?.watch?.cancel()
        productivity.job?.signing?.cancel()
        productivity.job = nil
        productivity.wantedJobID = nil
    }

    private func refuseToFollow(
        _ id: UUID,
        app: String,
        _ end: JobEnd,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        if let state = try? JobState(id: id, app: JobText(app).value, title: "", phase: .ended(end)) {
            await sendControl(.jobState(state), sessionID: sessionID, on: host)
        }
    }

    private func sendJobState(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let state = productivity.job?.tracker.state, let quiet = state.withoutNames else {
            return
        }
        let next = currentInputBlock == nil ? state : quiet
        guard next != productivity.job?.sent, let full = jobFrame(next), let fallback = jobFrame(quiet) else {
            return
        }
        history.recordJob(next, of: activePeerPublicKey?.hexString)
        productivity.job?.sent = next
        let wentOutInFull = try? await host.sendSelectedFrame(
            primary: full,
            fallback: fallback,
            forSession: sessionID,
            authorization: makeLiveMenuSendAuthorization()
        )
        if wentOutInFull == false, productivity.job?.sent == next {
            productivity.job?.sent = quiet
        }
        if case .asks = next.phase {
            await sendJobSign(sessionID: sessionID, on: host)
        }
    }

    private func jobFrame(_ state: JobState) -> WireFrame? {
        guard let payload = try? ControlMessage.jobState(state).encode() else {
            return nil
        }
        return try? WireFrame(channel: .control, payload: payload)
    }

    private func answerDialog(
        _ answer: JobAnswer,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> JobAnswerResult {
        guard let job = productivity.job, job.tracker.id == answer.jobID, job.tracker.asks(answer.dialogID) else {
            return .dialogChanged
        }
        guard job.answering == nil, let endsAt = job.signs.end(of: answer.sign, at: approvalDesk.monotonicNow()) else {
            return .notReady
        }
        let stop = StopMark()
        job.answering = stop
        defer { job.answering = nil }
        let (now, live) = (approvalDesk.monotonicNow, makeLiveMenuSendAuthorization())
        let isStillRight: @Sendable () -> Bool = { !stop.isSet && live.isAuthorized() && now() <= endsAt }
        switch answer.action {
        case .open:
            let opening = await accessibilityReader.opening(job.window)
            return await whenInputAllowed(
                answer,
                sessionID: sessionID,
                on: host,
                unless: { isStillRight() ? nil : .notReady },
                opening.perform
            )
        case let .press(button):
            guard let dialog = job.tracker.shownQuestion(answer.dialogID) else {
                return .dialogChanged
            }
            switch await accessibilityReader.prepare(button: Int(button), of: dialog, in: job.window) {
            case let .refused(result):
                return result
            case let .ready(press):
                let result = await logged(answer.dialogID, sessionID: sessionID, until: endsAt) {
                    await whenInputAllowed(
                        answer,
                        sessionID: sessionID,
                        on: host,
                        unless: { press.refusal(while: isStillRight) ?? (isStillRight() ? nil : .notReady) },
                        press.perform
                    )
                }
                if result == .done {
                    job.sendsAgain = true
                }
                return result
            }
        }
    }

    private func whenInputAllowed(
        _ answer: JobAnswer,
        sessionID: UUID,
        on host: HostSessionArbiter,
        unless refusal: @escaping @Sendable () -> JobAnswerResult?,
        _ action: @escaping @Sendable () -> JobAnswerResult
    ) async -> JobAnswerResult {
        guard let phase = await acceptedInputPhase(sessionID: sessionID, on: host) else {
            return currentInputBlock.map(JobAnswerResult.inputBlocked) ?? .notReady
        }
        let result: JobAnswerResult
        do {
            result = try await inputEngine.performWhenInputAllowed(
                surfaceRevision: answer.surfaceRevision,
                sessionID: sessionID,
                sessionPhase: phase,
                unless: refusal,
                action
            )
        } catch {
            await recover(from: error, sessionID: sessionID, on: host)
            result = (currentInputBlock ?? error.blockReason).map(JobAnswerResult.inputBlocked) ?? .notReady
        }
        await tellThePhoneOfALift(sessionID: sessionID, on: host)
        if result == .done || result == .unconfirmed {
            await captureCoordinator.advanceFrameFence()
        }
        return result
    }

    private func logged(
        _ dialogID: UUID,
        sessionID: UUID,
        until endsAt: ContinuousClock.Instant,
        press: () async -> JobAnswerResult
    ) async -> JobAnswerResult {
        guard let peer = approvingPeer(sessionID: sessionID) else {
            return .notReady
        }
        func line(_ outcome: CareAuditOutcome) -> CareAuditAttempt {
            CareAuditAttempt(
                deviceName: peer.deviceName,
                peerKeyFingerprint: peer.peerKeyFingerprint,
                sessionID: sessionID,
                requestID: dialogID,
                auditAction: .dialogButton,
                outcome: outcome
            )
        }
        let writer = care.approvalAuditWriter
        let (started, late) = (line(.started), line(.dialog(.notReady)))
        let reserving = Task { await writer.reserveForConfirm(started) }
        guard let written = await approvalDesk.limit.value(until: endsAt, of: { await reserving.value }) else {
            Task {
                if let reservation = await reserving.value {
                    _ = await writer.completeConfirm(late, reservation: reservation)
                }
            }
            return .notReady
        }
        guard let reservation = written else {
            return .failed
        }
        let result = await press()
        let finished = line(.dialog(result))
        await approvalDesk.waitForLog { await writer.completeConfirm(finished, reservation: reservation) }
        return result
    }
}
