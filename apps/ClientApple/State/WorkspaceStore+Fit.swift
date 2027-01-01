import CoreProtocol
import Foundation
import UIKit

extension WorkspaceStore {
    var isFitRunning: Bool {
        deviceDisplay.fitting.isWorking && canRequestDeviceDisplay
    }

    var fitMessage: OpenMessage? {
        guard case .fitted = deviceDisplay.fitting else {
            return nil
        }
        return OpenMessage(.displayFitted, words: String(localized: FitMessage.text), endsByItself: true)
    }

    func setFit(isOn: Bool) {
        guard !isOn else {
            startFit()
            return
        }
        advanceFit(.otherPicture)
        Task { await setVetroDisplay(isOn: false) }
    }

    func startFit(isPad: Bool = UIDevice.current.userInterfaceIdiom == .pad) {
        guard canStartFit, !asksForTheDropFirst() else {
            return
        }
        if firstScreen.wanted?.window != nil {
            stopWaitingForPlace()
        }
        advanceFit(.start(FitPlan(
            start: .person,
            earlierSetup: setupToLeave(isPad: isPad),
            earlierDisplayID: activeDisplayID,
            roomierSizes: roomierSizes,
            hasMacDisplay: hasMacDisplay
        )))
    }

    private var canStartFit: Bool {
        !deviceDisplay.fitting.isWorking && !isVetroDisplayOn && block(of: .vetroDisplay) == nil
            && windows.arranging == nil && displayFocusState.pendingRequestID == nil
    }

    var offersTheOnlyDisplay: Bool {
        !hasMacDisplay && canStartFit
    }

    func makeTheOnlyDisplay() {
        dismissSurfaceNotice()
        startFit()
    }

    func bringWindowToSavedDisplay() {
        guard windows.arranging == nil else {
            return
        }
        advanceFit(.start(FitPlan(
            start: .savedChoice,
            earlierDisplayID: activeDisplayID,
            roomierSizes: roomierSizes,
            hasMacDisplay: hasMacDisplay
        )))
    }

    func advanceFit(_ event: FitEvent) {
        let wasWorking = deviceDisplay.fitting.isWorking
        let next = deviceDisplay.fitting.step(event, hasMacDisplay: hasDisplayBesideVetro)
        deviceDisplay.fitting = next.state
        next.effects.forEach(perform)
        if wasWorking, !deviceDisplay.fitting.isWorking, !faceIDLockController.shouldBlockVideoFrames {
            askForRecentWindowsSoon()
        }
    }

    func leaveFit() {
        advanceFit(.otherPicture)
        guard windows.arranging?.work == .fit else {
            return
        }
        productivity.windowArrangeTask?.cancel()
        productivity.windowArrangeTask = nil
        productivity.windows.arranging = nil
    }

    func fitPictureChanged() {
        guard displayFocusState.pendingRequestID == nil, !deviceDisplay.isFirstRequestDue else {
            return
        }
        advanceFit(isVirtualDisplayActive ? .displayShown : .displayMissing)
    }

    func fitWindowAnswered(_ arranging: ClientWindowsState.Arranging, problem: ClientWindowsState.Problem?) {
        if let problem {
            advanceFit(.refused(problem))
            return
        }
        if deviceDisplay.fitting.plan?.start == .person {
            finishArranging(arranging)
        }
        advanceFit(.arranged)
    }

    private func setupToLeave(isPad: Bool) -> ScreenSetup? {
        guard !isPad, !screenSetup.hasGamepad, screenState.setupBeforeTabletop == nil,
              screenSetup.view == .split || screenSetup.isKeyboardShown
        else {
            return nil
        }
        return screenSetup
    }

    private var roomierSizes: [MacTextSize] {
        guard deviceDisplay.fit?.offersTextSizes != false else {
            return []
        }
        return Array(MacTextSize.allCases.drop { $0 != deviceDisplay.choice.textSize }.dropFirst())
    }

    private func perform(_ effect: FitEffect) {
        switch effect {
        case .askForWindows: askForFitWindows()
        case .showWholePicture: showFit(view: .full, isKeyboardShown: false)
        case let .askForDisplay(size): askForFittedDisplay(size)
        case let .arrange(window): bringFitWindow(window)
        case .saveView: saveScreenSetup()
        case .closeSheet: displayFocusState.isDisplayFocusSheetPresented = false
        case let .restoreView(plan): restoreView(of: plan)
        case let .endDisplay(keepsChoice): endFittedDisplay(keepsChoice: keepsChoice)
        case let .showEarlierDisplay(plan): showEarlierDisplay(of: plan)
        case let .tell(problem): showWindowsProblem(problem)
        }
    }

    private func askForFitWindows() {
        guard isWindowArrangementKnownToMac else {
            advanceFit(.listFailed(.arrangementNoAnswer))
            return
        }
        if let block = reportedWindowBlock {
            advanceFit(.listFailed(.blocked(block)))
        } else {
            loadWindows()
        }
    }

    private func showFit(view: ScreenView, isKeyboardShown: Bool) {
        var setup = screenSetup
        (setup.view, setup.isKeyboardShown) = (view, isKeyboardShown)
        applyScreenSetup(setup)
        keyboardFollow.follow.personChangedKeyboard(isShown: isKeyboardShown)
    }

    func restoreView(of plan: FitPlan) {
        guard let earlier = plan.earlierSetup else {
            return
        }
        showFit(view: earlier.view, isKeyboardShown: earlier.isKeyboardShown)
        saveScreenSetup()
    }

    private func askForFittedDisplay(_ size: MacTextSize?) {
        deviceDisplay.roomierSize = size
        deviceDisplay.sent = nil
        deviceDisplay.isFirstRequestDue = true
        settleDeviceDisplay()
    }

    private func bringFitWindow(_ key: WindowKey) {
        guard displayFocusState.pendingRequestID == nil, windows.arranging == nil else {
            return
        }
        guard canArrangeWindows, let displayID = activeDisplayID,
              let window = windows.board?.window(key)
        else {
            advanceFit(.refused(windowBlock.map(ClientWindowsState.Problem.blocked) ?? .windowGone))
            return
        }
        startArranging(.one(window.identity), on: displayID, as: .fit)
    }

    private func endFittedDisplay(keepsChoice: Bool) {
        deviceDisplay.roomierSize = nil
        guard mayHaveVetroDisplay else {
            deviceDisplay.isFirstRequestDue = keepsChoice
            advanceFit(.displayMissing)
            return
        }
        Task.immediate {
            if keepsChoice {
                await requestVetroDisplay(nil)
            } else {
                await setVetroDisplay(isOn: false)
            }
        }
    }

    private func showEarlierDisplay(of plan: FitPlan) {
        guard case let .connected(_, displays, _) = connectionState, let id = plan.earlierDisplayID,
              id != activeDisplayID, displays.contains(where: { $0.id == id })
        else {
            return
        }
        Task.immediate { await selectDisplay(id, keepsNotice: true) }
    }
}
