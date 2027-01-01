import CapturePipeline
import CoreProtocol
import Foundation
import NetworkAdapters
import VirtualDisplayRuntime

extension HostSessionController {
    static func offeredFeatures(
        _ features: ProtocolFeatureSet,
        _ onlyThisDisplay: OnlyThisDisplayDriver?,
        _ blackScreens: HostBlackScreensServices?,
        _ microphone: HostMicrophoneDevice?
    ) -> ProtocolFeatureSet {
        features
            .subtracting(onlyThisDisplay == nil ? .onlyThisDisplay : [])
            .subtracting(blackScreens == nil ? .blackScreens : [])
            .union(microphone == nil ? [] : .microphone)
    }

    static func makeCapture(
        _ source: any DisplayCaptureSource,
        _ encoderFactory: @escaping CaptureSessionCoordinator.EncoderFactory,
        _ blackScreens: HostBlackScreensServices?
    ) -> (CaptureSessionCoordinator, HostBlackScreens?) {
        let capture = CaptureSessionCoordinator(
            captureSource: source,
            hiddenProcess: blackScreens?.hiddenProcess ?? HiddenProcess(),
            encoderFactory: encoderFactory
        )
        return (capture, blackScreens.map { HostBlackScreens(services: $0, capture: capture) })
    }

    var offersBlackScreens: Bool {
        blackScreens != nil
    }

    func setStartsWithBlackScreens(_ isOn: Bool) {
        sharing.startsWithBlackScreens = isOn
        sharing.settings.setStartsWithBlackScreens(isOn)
    }

    func startWithBlackScreens(sessionID: UUID, on host: HostSessionArbiter) {
        guard sharing.startsWithBlackScreens, blackScreens != nil else {
            return
        }
        let wish = wishForBlackScreens()
        Task {
            if await turnOnBlackScreens(wish, sessionID: sessionID) == .screensStillShow {
                await refuseBlackScreens(.screensStillShow, requestID: UUID(), sessionID: sessionID, on: host)
            }
            await publishBlackScreensIfChanged()
        }
    }

    func handleBlackScreensMessage(_ message: BlackScreensMessage, sessionID: UUID, on host: HostSessionArbiter) {
        guard let blackScreens, case let .set(requestID, isOn) = message else {
            return
        }
        guard isOn else {
            surfaceState.owesBlackScreens = false
            surfaceState.blackScreensWish = nil
            blackScreens.turnOff()
            blackScreens.answers.run { [weak self] in await self?.publishBlackScreens(sessionID: sessionID) }
            return
        }
        guard blackScreens.hasScreen else {
            blackScreens.answers.run { [weak self] in
                await self?.refuseBlackScreens(.noScreen, requestID: requestID, sessionID: sessionID, on: host)
            }
            return
        }
        let wish = wishForBlackScreens()
        blackScreens.answers.run { [weak self] in
            guard let self else {
                return
            }
            if let refusal = await self.turnOnBlackScreens(wish, sessionID: sessionID) {
                await self.refuseBlackScreens(refusal, requestID: requestID, sessionID: sessionID, on: host)
            } else {
                self.surfaceState.owesBlackScreens = false
                await self.publishBlackScreens(sessionID: sessionID)
            }
        }
    }

    func endBlackScreens() {
        surfaceState.blackScreensWish = nil
        guard blackScreens?.turnOff() == true, let sessionID = activeSessionID else {
            return
        }
        Task { await publishBlackScreens(sessionID: sessionID) }
    }

    func endBlackScreensWithoutHelper(sessionID: UUID) async {
        let isRefusal = blackScreens?.isOnOrStarting == true
        endBlackScreens()
        await blackScreens?.waitUntilThePictureIsBack()
        if isRefusal, let sessionArbiter {
            await refuseBlackScreens(.screensStillShow, requestID: UUID(), sessionID: sessionID, on: sessionArbiter)
        }
    }

    func leaveOutOfTheBlackScreens(_ resolution: VirtualDisplayResolution) {
        if case let .virtualDisplay(displayID, _) = resolution {
            blackScreens?.leaveOut(displayID)
        }
    }

    func moveBlackScreensToTheDisplays() async {
        guard let blackScreens, let sessionID = activeSessionID else {
            return
        }
        await blackScreens.leaveOut(virtualDisplayManager.activeVirtualDisplayID(for: sessionID))
        await publishBlackScreensIfChanged()
    }

    private func publishBlackScreensIfChanged() async {
        guard let blackScreens, let sessionID = activeSessionID, let sessionArbiter,
              surfaceState.lastSentBlackScreens != blackScreens.areShown
        else {
            return
        }
        await publishBlackScreens(sessionID: sessionID)
        if blackScreens.isOn, !blackScreens.hasScreen {
            await refuseBlackScreens(.noScreen, requestID: UUID(), sessionID: sessionID, on: sessionArbiter)
        }
    }

    private func wishForBlackScreens() -> UUID {
        let wish = UUID()
        surfaceState.blackScreensWish = wish
        return wish
    }

    private func turnOnBlackScreens(_ wish: UUID, sessionID: UUID) async -> BlackScreensRefusal? {
        guard let blackScreens else {
            return .screensStillShow
        }
        if let block = await blackScreensBlock(sessionID: sessionID) {
            return block
        }
        let displayID = await virtualDisplayManager.activeVirtualDisplayID(for: sessionID)
        guard surfaceState.blackScreensWish == wish else {
            return await blackScreensBlock(sessionID: sessionID)
        }
        let start = await blackScreens.turnOn(leavingOut: displayID) { [weak self] in
            self?.surfaceState.blackScreensWish = nil
            Task { await self?.publishBlackScreens(sessionID: sessionID) }
        }
        switch start {
        case .black: return nil
        case .stopped: return await blackScreensBlock(sessionID: sessionID)
        case .failed: return blackScreens.hasScreen ? .screensStillShow : .noScreen
        }
    }

    private func blackScreensBlock(sessionID: UUID) async -> BlackScreensRefusal? {
        guard await evaluateInteractiveAccess(forSession: sessionID, needsPicture: false) == .allowed else {
            return .noControl
        }
        return surfaceState.isCaptureSuppressedByUserStop ? .sharingStopped : nil
    }

    private func refuseBlackScreens(
        _ reason: BlackScreensRefusal,
        requestID: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard await canSendBlackScreens(sessionID: sessionID) else {
            return
        }
        await sendControl(.blackScreens(.refused(requestID: requestID, reason)), sessionID: sessionID, on: host)
    }

    private func publishBlackScreens(sessionID: UUID) async {
        guard let blackScreens, let sessionArbiter, await canSendBlackScreens(sessionID: sessionID) else {
            return
        }
        let isShown = blackScreens.areShown
        surfaceState.lastSentBlackScreens = isShown
        await sendControl(.blackScreens(.state(isOn: isShown)), sessionID: sessionID, on: sessionArbiter)
    }

    private func canSendBlackScreens(sessionID: UUID) async -> Bool {
        let features = await sessionArbiter?.negotiatedFeatures(for: sessionID)
        return features?.contains(.blackScreens) == true && activeSessionID == sessionID && activeSessionWelcomeSent
    }
}
