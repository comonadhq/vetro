import CoreProtocol
import Foundation
import TransportCore

enum MacTarget: Equatable, Sendable {
    case desktop
    case window(RecentWindow)
    case function(VetroFunction)
    case menus(word: String)
    case thisDeviceSignIn
}

struct WantedPlace: Equatable, Sendable {
    let connectToken: UUID
    let target: MacTarget
    var identity: WindowIdentity?

    var window: RecentWindow? {
        if case let .window(window) = target { window } else { nil }
    }
}

extension WorkspaceStore {
    private static let blocksWithNoList: Set<InputBlockReason?> = [
        .screenRecordingMissing, .sharingStopped, .screenLocked
    ]

    func recentWindows(of host: PairedHostRecord) -> RecentWindows? {
        firstScreen.windows[host.publicKeyHex].flatMap { $0.isFresh(at: firstScreen.now) ? $0 : nil }
    }

    func windowsInReach(of host: PairedHostRecord) -> [RecentWindow] {
        guard !macState(of: host).isUnlikelyToAnswer, !firstScreen.refusals.contains(host.publicKeyHex) else {
            return []
        }
        return recentWindows(of: host)?.shown ?? []
    }

    func openMac(
        _ host: PairedHostRecord,
        at target: MacTarget = .desktop,
        over route: TransportRoute? = nil
    ) {
        let token = UUID()
        firstScreen.wanted = target == .desktop ? nil : WantedPlace(connectToken: token, target: target)
        Task {
            try? await connect(to: host, preferredRoute: route, replacePendingConnect: true, connectToken: token)
            if activeConnectToken != token, activeSessionToken != token {
                dropWantedPlace(of: token)
            }
        }
    }

    func dropWantedPlace(of token: UUID) {
        if firstScreen.wanted?.connectToken == token {
            firstScreen.wanted = nil
        }
    }

    func moveWantedPlace(from earlier: UUID, to token: UUID) {
        if let wanted = firstScreen.wanted, wanted.connectToken == earlier {
            firstScreen.wanted = WantedPlace(connectToken: token, target: wanted.target)
        }
    }

    func openWantedPlace(token: UUID) async {
        guard let wanted = firstScreen.wanted, wanted.connectToken == token,
              !faceIDLockController.shouldBlockVideoFrames
        else {
            firstScreen.wanted = nil
            return
        }
        switch wanted.target {
        case .desktop:
            firstScreen.wanted = nil
        case .window:
            deviceDisplay.isFirstRequestDue = false
            await askForWindows()
        case let .function(function):
            firstScreen.wanted = nil
            if !hasOpenPage {
                firstScreen.arrived = function
            }
        case let .menus(word):
            firstScreen.wanted = nil
            if !hasOpenPage {
                openMenuSearch()
                setMenuSearchWord(word)
            }
        case .thisDeviceSignIn:
            firstScreen.wanted = nil
            if !hasOpenPage {
                openSignInOfThisDevice()
            }
        }
    }

    var hasOpenPage: Bool {
        openPage != nil || pairingEntry != nil || tailnetSignInSheet != nil || isPlanPagePresented
    }

    func askAgainForWantedWindow() async {
        guard let wanted = firstScreen.wanted, wanted.window != nil, wanted.identity == nil,
              inputBlockReason != .screenLocked, !faceIDLockController.shouldBlockVideoFrames
        else {
            return
        }
        guard !Self.blocksWithNoList.contains(inputBlockReason) else {
            if displayFocusState.activeOutcome != nil {
                wantedWindowDidNotOpen()
            }
            return
        }
        await askForWindows()
    }

    func openWantedWindow() async {
        guard let wanted = firstScreen.wanted, let window = wanted.window, wanted.identity == nil,
              inputBlockReason != .screenLocked, !faceIDLockController.shouldBlockVideoFrames
        else {
            return
        }
        guard let match = displayFocusState.availableWindows.first(where: { $0.identity.key == window.id }) else {
            displayFocusState.surfaceNoticeBanner = "The Mac does not show this window now. You see the desktop."
            wantedWindowDidNotOpen()
            settleDeviceDisplay()
            return
        }
        firstScreen.wanted?.identity = match.identity
        await focusWindow(match.identity)
    }

    func stopWaitingForPlace() {
        if connectionState.isConnected, let wanted = firstScreen.wanted, wanted.window != nil, wanted.identity == nil {
            wantedWindowDidNotOpen()
        } else {
            firstScreen.wanted = nil
        }
    }

    func wantedWindowDidNotOpen() {
        firstScreen.wanted = nil
        deviceDisplay.isFirstRequestDue = deviceDisplay.choice.isOn
    }

    func surfaceRequestStarts(_ kind: PendingSurfaceRequestKind) {
        switch kind {
        case .selectDisplay, .focusWindow:
            let plan = deviceDisplay.fitting.planWithTemporaryView
            leaveFit()
            if let plan {
                restoreView(of: plan)
            }
        case .configureVirtualDisplay, .onlyThisDisplay, .surfaceSync: break
        }
        guard let wanted = firstScreen.wanted, kind != wanted.identity.map(PendingSurfaceRequestKind.focusWindow) else {
            return
        }
        if kind != .surfaceSync || wanted.identity != nil {
            firstScreen.wanted = nil
        }
    }

    func askForRecentWindows() async {
        guard !displayFocusState.isDisplayFocusSheetPresented, displayFocusState.pendingRequestID == nil,
              firstScreen.wanted == nil, !Self.blocksWithNoList.contains(inputBlockReason),
              !deviceDisplay.fitting.isWorking
        else {
            return
        }
        await askForWindows()
    }

    func askForWindows() async {
        guard connectionState.isConnected else {
            return
        }
        let requestID = UUID()
        displayFocusState.pendingWindowListRequestID = requestID
        let sent = await sendControlMessageChecked(.listWindows(requestID: requestID))
        if !sent, displayFocusState.pendingWindowListRequestID == requestID {
            displayFocusState.pendingWindowListRequestID = nil
        }
    }

    func forgetOldWindows() {
        let now = clock()
        firstScreen.windows = firstScreen.windows.filter { key, windows in
            key == activeConnectedHostPublicKeyHex || windows.isFresh(at: now)
        }
        windowIcons.images = windowIcons.images.filter { key, _ in
            key == activeConnectedHostPublicKeyHex || firstScreen.windows[key] != nil
        }
    }

    func forgetOldWindowsSoon() {
        let life = firstScreen.windowsLife
        Task { [weak self] in
            try? await Task.sleep(for: life)
            self?.forgetOldWindows()
        }
    }

    func askForRecentWindowsSoon() {
        firstScreen.windowsTask?.cancel()
        let pause = firstScreen.windowsPause
        firstScreen.windowsTask = Task { [weak self] in
            try? await Task.sleep(for: pause)
            if !Task.isCancelled {
                await self?.askForRecentWindows()
            }
        }
    }

    func noteWindows(_ windows: [WindowDescriptor]) {
        guard let key = activeConnectedHostPublicKeyHex, !Self.blocksWithNoList.contains(inputBlockReason) else {
            return
        }
        firstScreen.windows[key] = RecentWindows(
            all: windows.filter { $0.availability == .visible }.map(RecentWindow.init),
            frontApp: frontmostAppBundleID?.value,
            atUnixSeconds: clock()
        )
        requestWindowIcons(windows)
    }
}
