import CoreProtocol
import Foundation
import NetworkAdapters

struct HostFirstPicture: Sendable {
    let displays: [DisplayDescriptor]
    let outcome: SurfaceOutcome
}

struct HostFirstPictureStart: Sendable {
    let task: Task<HostFirstPicture, Never>

    func picture(within limit: Duration) async -> HostFirstPicture? {
        let (answers, answer) = AsyncStream<HostFirstPicture?>.makeStream()
        let wait = Task { await answer.yield(task.value) }
        let late = Task {
            if await (try? Task.sleep(for: limit)) != nil {
                answer.yield(nil)
            }
        }
        defer {
            late.cancel()
            wait.cancel()
        }
        for await first in answers {
            return first
        }
        return nil
    }
}

extension HostSessionController {
    var waitsForFirstPicture: Bool {
        surfaceState.activeOutcome == nil
    }

    var refusesInputBeforeFirstPicture: Bool {
        waitsForFirstPicture && !power.powerControlPort.isScreenLockedForInput()
    }

    var phoneHadPicture: Bool {
        surfaceState.activeWelcomeGate?.hasSentPicture == true
    }

    func startFirstPicture(
        sessionID: UUID,
        codec: VideoCodec,
        welcomeGate: WelcomeFrameGate
    ) -> HostFirstPictureStart {
        HostFirstPictureStart(task: Task { @MainActor in
            let question = watchForTheScreenQuestion()
            let outcome = await withPendingSurfaceActivation(sessionID: sessionID, on: sessionArbiter) {
                await startInitialSurfaceForSession(sessionID: sessionID, codec: codec, welcomeGate: welcomeGate)
            }
            question.cancel()
            noteScreen(.captureEnded)
            let displays = await listAdvertisedDisplays(for: sessionID) ?? []
            return HostFirstPicture(displays: displays, outcome: outcome)
        })
    }

    func firstPicture(from start: HostFirstPictureStart, sessionID: UUID) async -> HostFirstPicture? {
        let first = await start.picture(within: firstPictureTime)
        if activeSessionID == sessionID {
            surfaceState.owesFirstOutcome = first == nil
            surfaceState.owesBlackScreens = true
        }
        return first
    }

    func finishFirstPicture(
        _ first: HostFirstPicture?,
        from start: HostFirstPictureStart,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) {
        if first == nil {
            Task { await sendLateFirstPicture(from: start, sessionID: sessionID, on: host) }
        } else {
            startOwedBlackScreens(sessionID: sessionID, on: host)
        }
    }

    func startOwedBlackScreens(sessionID: UUID, on host: HostSessionArbiter) {
        guard surfaceState.owesBlackScreens, hasReadySurface else {
            return
        }
        surfaceState.owesBlackScreens = false
        startWithBlackScreens(sessionID: sessionID, on: host)
    }

    func sendOwedOutcome(before answer: SurfaceOutcome, sessionID: UUID, on host: HostSessionArbiter) async {
        guard surfaceState.owesFirstOutcome, activeSessionWelcomeSent else {
            return
        }
        surfaceState.owesFirstOutcome = false
        if answer.requestID != nil, let first = try? SurfaceOutcome(
            requestID: nil,
            surfaceRevision: answer.surfaceRevision,
            surface: answer.surface
        ) {
            await sendControl(.surfaceChanged(first), sessionID: sessionID, on: host)
        }
    }

    func showThePictureInTheSession() async {
        guard isScreenRecordingUnavailable, let sessionID = activeSessionID, let host = sessionArbiter else {
            return
        }
        await pushLatestDisplays(sessionID: sessionID, on: host)
        await restartCaptureAfterUnlock(sessionID: sessionID, on: host)
    }

    private func sendLateFirstPicture(
        from start: HostFirstPictureStart,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        let first = await start.task.value
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        await pushLatestDisplays(sessionID: sessionID, on: host)
        if surfaceState.activeOutcome == first.outcome {
            await publishSurfaceOutcome(first.outcome, sessionID: sessionID, on: host)
        }
    }
}
