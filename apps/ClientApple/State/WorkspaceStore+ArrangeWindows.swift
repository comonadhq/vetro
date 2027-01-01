import CoreProtocol
import Foundation
import SwiftUI

extension WorkspaceStore {
    var windows: ClientWindowsState {
        productivity.windows
    }

    var isWindowArrangementKnownToMac: Bool {
        negotiatedProtocolFeatures?.contains(.windowArrangement) == true
    }

    var reportedWindowBlock: InputBlockReason? {
        inputBlockReason == .passwordField ? nil : inputBlockReason
    }

    var windowBlock: InputBlockReason? {
        reportedWindowBlock ?? windows.blocked
    }

    var hidesWindowNames: Bool {
        windowBlock?.hidesWindowNames == true
    }

    var canArrangeWindows: Bool {
        isWindowArrangementKnownToMac && windowBlock == nil
    }

    var isWindowTapPossible: Bool {
        switch deviceDisplay.fitting {
        case .findingWindow, .makingDisplay, .bringingWindow:
            true
        case .goingBack:
            false
        case .idle, .fitted:
            !windows.isBusy && displayFocusState.pendingRequestID == nil
                && displayFocusState.pendingWindowListRequestID == nil
        }
    }

    var isDisplayTapPossible: Bool {
        deviceDisplay.fitting.isWorking || (displayFocusState.pendingRequestID == nil && windows.arranging == nil)
    }

    var arrangedDisplayID: UInt32? {
        guard activeDisplayID == nil, case let .connected(_, displays, _) = connectionState else {
            return activeDisplayID
        }
        let last = displays.first { $0.id == displayFocusState.lastDisplayID }
        return (last ?? displays.first)?.id
    }

    var shownWindows: [ShownWindow] {
        guard isWindowArrangementKnownToMac else {
            return displayFocusState.availableWindows.map { ShownWindow(window: $0, isHere: true) }
        }
        return windows.board?.shown(on: arrangedDisplayID) ?? []
    }

    func loadWindows() {
        productivity.windowListTask?.cancel()
        guard connectionState.isConnected, windows.arranging == nil else {
            return
        }
        guard isWindowArrangementKnownToMac else {
            productivity.windowListTask = Task {
                if displayFocusState.availableWindows.isEmpty {
                    await refreshWindowCatalog()
                } else {
                    await askForWindows()
                }
            }
            return
        }
        guard firstScreen.wanted?.window == nil else {
            return
        }
        let id = UUID()
        let limit = productivityConfig.windowAnswerLimit
        productivity.windows.listID = id
        productivity.windowListTask = Task { @MainActor [weak self] in
            let isSent = await self?.sendControlMessageChecked(.windows(.list(requestID: id))) == true
            if isSent {
                try? await Task.sleep(for: limit)
            }
            guard let self, !Task.isCancelled, self.windows.listID == id else {
                return
            }
            self.productivity.windows.listID = nil
            self.productivity.windows.board = nil
            self.productivity.windows.problem = .noAnswer
            self.advanceFit(.listFailed(.arrangementNoAnswer))
        }
    }

    func reportedWindowBlockChanged() {
        if case .blocked = windows.problem {
            productivity.windows.problem = nil
        }
        if reportedWindowBlock?.hidesWindowNames != true {
            loadWindows()
        }
    }

    func tapWindow(_ window: ShownWindow) {
        let identity = window.window.identity
        guard canArrangeWindows else {
            showAlone(identity)
            return
        }
        arrangeWindows(window.isHere ? .one(identity) : .bringHere(identity), as: .row(window.id))
    }

    func tapOneWindow() {
        guard let front = windows.board?.windows.first?.window.identity else {
            return
        }
        if canArrangeWindows {
            arrangeWindows(.one(front), as: .one)
        } else {
            showAlone(front)
        }
    }

    func tapTwoWindows() {
        guard let pair = windows.board?.pair, pair.count == 2 else {
            return
        }
        arrangeWindows(.two(pair[0].identity, pair[1].identity), as: .two)
    }

    func chooseWindow(_ window: WindowIdentity, forHalf half: Int) {
        if let arrangement = windows.board?.pair(replacing: half, with: window) {
            arrangeWindows(arrangement, as: .half(half))
        }
    }

    func dismissWindowsProblem() {
        productivity.windows.problem = nil
        dismissSurfaceNotice()
    }

    func updateMacForWindows() async {
        displayFocusState.isDisplayFocusSheetPresented = false
        await openHostUpdateSheet()
    }

    func closeWindows() {
        productivity.windows.problem = nil
        if !deviceDisplay.fitting.isWorking {
            productivity.windowListTask?.cancel()
            productivity.windows.listID = nil
        }
    }

    func handleIncomingWindows(_ message: WindowsMessage) async {
        switch message {
        case let .listed(id, answer):
            guard windows.listID == id else {
                return
            }
            productivity.windowListTask?.cancel()
            productivity.windows.listID = nil
            if windows.problem == .noAnswer {
                productivity.windows.problem = nil
            }
            switch answer {
            case let .board(board):
                productivity.windows.board = board
                productivity.windows.blocked = nil
                requestWindowIcons(board.windows.map(\.window))
                advanceFit(.listed(board.windows.map(\.window.identity.key)))
            case let .blocked(reason):
                windowIcons.pending = nil
                productivity.windows.board = nil
                productivity.windows.blocked = reason
                advanceFit(.listFailed(.blocked(reason)))
            }
        case let .arranged(id, outcome):
            if let arranging = windows.arranging, arranging.id == id {
                await endArranging(arranging, outcome: outcome)
            }
        case let .icon(id, icon):
            await receiveWindowIcon(icon, for: id)
        case .list, .arrange, .icons:
            break
        }
    }

    func continueArranging() async {
        fitPictureChanged()
        guard let arranging = windows.arranging, arranging.waitsForDisplay,
              displayFocusState.pendingRequestID == nil
        else {
            return
        }
        guard activeDisplayID == arranging.displayID else {
            await endArranging(arranging, outcome: .displayGone)
            return
        }
        productivity.windows.arranging?.waitsForDisplay = false
        await sendArrangement(arranging)
    }

    func endArrangingWithNoDisplay() async {
        advanceFit(.displayMissing)
        if let arranging = windows.arranging, arranging.waitsForDisplay {
            await endArranging(arranging, outcome: nil)
        }
    }

    func forgetWindows() {
        windowIcons.pending = nil
        productivity.windowListTask?.cancel()
        productivity.windowArrangeTask?.cancel()
        productivity.windows = ClientWindowsState(doneCount: windows.doneCount)
    }

    func hideWindowsForLock() {
        advanceFit(.locked)
        forgetWindows()
        displayFocusState.isDisplayFocusSheetPresented = false
        displayFocusState.availableWindows = []
    }

    private func showAlone(_ window: WindowIdentity) {
        displayFocusState.isDisplayFocusSheetPresented = false
        Task { await focusWindow(window) }
    }

    private func arrangeWindows(_ arrangement: WindowArrangement, as work: ClientWindowsState.Work) {
        guard canArrangeWindows, isWindowTapPossible, let displayID = displayOfATap else {
            return
        }
        if deviceDisplay.fitting.isWorking {
            leaveFit()
            deviceDisplay.isFirstRequestDue = false
        }
        startArranging(arrangement, on: displayID, as: work)
    }

    private var displayOfATap: UInt32? {
        if case let .makingDisplay(plan, _) = deviceDisplay.fitting, let earlier = plan.earlierDisplayID {
            return earlier
        }
        return arrangedDisplayID
    }

    func startArranging(
        _ arrangement: WindowArrangement,
        on displayID: UInt32,
        as work: ClientWindowsState.Work
    ) {
        let arranging = ClientWindowsState.Arranging(
            id: UUID(),
            arrangement: arrangement,
            displayID: displayID,
            work: work,
            waitsForDisplay: activeDisplayID != displayID || displayFocusState.pendingRequestID != nil
        )
        productivity.windows.problem = nil
        productivity.windows.arranging = arranging
        productivity.windowArrangeTask = Task { @MainActor [weak self] in
            if arranging.waitsForDisplay {
                await self?.selectDisplay(displayID)
            } else {
                await self?.sendArrangement(arranging)
            }
        }
    }

    private func sendArrangement(_ arranging: ClientWindowsState.Arranging) async {
        let message = ControlMessage.windows(.arrange(
            requestID: arranging.id,
            displayID: arranging.displayID,
            arranging.arrangement
        ))
        let isSent = await sendControlMessageChecked(message)
        guard windows.arranging?.id == arranging.id else {
            return
        }
        guard isSent else {
            await endArranging(arranging, outcome: nil)
            return
        }
        let limit = productivityConfig.windowArrangeLimit
        productivity.windowArrangeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: limit)
            guard let self, !Task.isCancelled, self.windows.arranging?.id == arranging.id else {
                return
            }
            await self.endArranging(arranging, outcome: nil)
        }
    }

    private func endArranging(
        _ arranging: ClientWindowsState.Arranging,
        outcome: WindowArrangeOutcome?
    ) async {
        productivity.windowArrangeTask = nil
        productivity.windows.arranging = nil
        let problem = problem(of: outcome)
        guard arranging.work != .fit else {
            fitWindowAnswered(arranging, problem: problem)
            return
        }
        guard let problem else {
            finishArranging(arranging)
            return
        }
        if case let .refused(refusal, app) = problem, arranging.arrangement.windows.count == 1,
           let window = arranging.arrangement.windows.first {
            await showRefusedWindow(window, refusal: refusal, app: app)
            return
        }
        showWindowsProblem(problem)
    }

    private func problem(of outcome: WindowArrangeOutcome?) -> ClientWindowsState.Problem? {
        switch outcome {
        case .done: nil
        case .refused(.windowGone, _): .windowGone
        case let .refused(refusal, windowID): .refused(refusal, app: windows.board?.app(of: windowID) ?? "")
        case .displayGone: .displayGone
        case let .blocked(reason): .blocked(reason)
        case nil: .arrangementNoAnswer
        }
    }

    func showWindowsProblem(_ problem: ClientWindowsState.Problem) {
        guard displayFocusState.isDisplayFocusSheetPresented else {
            displayFocusState.surfaceNoticeBanner = problem.message
            return
        }
        productivity.windows.problem = problem
        loadWindows()
    }

    func finishArranging(_ arranging: ClientWindowsState.Arranging) {
        productivity.windows.doneCount += 1
        setZoomScale(1)
        let ids = arranging.arrangement.windows.map(\.windowID)
        let names = ids.compactMap { id in
            windows.board?.windows.first { $0.window.identity.windowID == id }?.window
        }
        AccessibilityNotification.Announcement(WindowNames.text(for: names)).post()
        if case .half = arranging.work {
            loadWindows()
        } else {
            displayFocusState.isDisplayFocusSheetPresented = false
        }
    }

    private func showRefusedWindow(_ window: WindowIdentity, refusal: WindowRefusal, app: String) async {
        displayFocusState.isDisplayFocusSheetPresented = false
        await focusWindow(window)
        if refusal != .tooLarge {
            displayFocusState.surfaceNoticeBanner = refusal.message(app: app)
        }
    }
}

private extension InputBlockReason {
    var hidesWindowNames: Bool {
        switch self {
        case .screenLocked, .sharingStopped, .screenRecordingMissing: true
        case .viewOnly, .accessibilityMissing, .passwordField: false
        }
    }
}

extension WindowRefusal {
    func message(app: String) -> LocalizedStringResource {
        switch self {
        case .cannotMove: "macOS does not let Vetro move \(app). Move the window on the Mac."
        case .notAllowed: "Vetro cannot control \(app). Open Vetro on the Mac and allow control of all apps."
        case .notResponding: "\(app) does not respond. Look at the Mac."
        case .tooLarge: "\(app) is too large for this display. Choose a smaller window."
        case .windowGone: "The Mac cannot show this window now. Choose another window in Windows."
        }
    }
}

extension ClientWindowsState.Problem {
    var message: LocalizedStringResource {
        switch self {
        case .noAnswer, .arrangementNoAnswer: "The Mac gave no answer."
        case .noWindow: "The Mac shows no window now. Open one on the Mac."
        case .displayGone: "This display is not connected now. Choose another display in Windows."
        case .windowGone: "The Mac cannot show this window now. Choose another window in Windows."
        case let .blocked(reason): reason.title
        case let .refused(refusal, app): refusal.message(app: app)
        }
    }
}
