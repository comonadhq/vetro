import Foundation
import UIKit

struct StartRuntime {
    var choices = StartChoices()
    var hasOpened = false
    var isSkipped = false
    var openMac: String?
    var routeWait = Duration.seconds(3)
}

extension WorkspaceStore {
    var startChoices: StartChoices {
        start.choices
    }

    func changeStart(_ change: (inout StartChoices) -> Void) {
        change(&start.choices)
        StartPreference.save(start.choices, to: productivityConfig.toolbarDefaults)
    }

    func startScreen(isPad: Bool = UIDevice.current.userInterfaceIdiom == .pad) {
        screenState.setupBeforeTabletop = nil
        screenState.typingView = .idle
        closeSpeedCard()
        let hostKey = activeConnectedHostPublicKeyHex
        if hostKey == nil || hostKey == screenState.shownHostKey {
            cursorState.forgetTrackpad()
        } else {
            cursorState = cursorState.startedOver
            screenState.settledZoom = cursorState.settledZoom
        }
        screenState.shownHostKey = hostKey
        let defaults = productivityConfig.toolbarDefaults
        let lastUsed = hostKey.flatMap { ScreenSetupPreference.load(hostKey: $0, from: defaults) }
        let setup = startChoices.setup(of: hostKey).screen(lastUsed: lastUsed, isPad: isPad)
        if let hostKey {
            ScreenSetupPreference.save(setup, hostKey: hostKey, to: defaults)
        }
        if screenState.hasHardwareInput {
            screenState.setupBeforeHardwareInput = setup
            applyScreenSetup(setup.forHardwareInput)
        } else {
            applyScreenSetup(setup)
        }
    }

    func rememberOpenMac() {
        guard isSceneActive || (start.openMac == nil && connectionState.isConnected) else {
            return
        }
        guard connectionState.isConnected else {
            let isOpen = returnsToAVisit && failoverStatus != .exhausted
            start.openMac = isOpen ? failoverTargetHost?.publicKeyHex : nil
            return
        }
        let isGoingToSleep = productivity.suppressAutoFailoverForSleepToken.map { $0 == activeSessionToken } ?? false
        start.openMac = isGoingToSleep ? nil : activeConnectedHostPublicKeyHex
    }

    func forgetLeftOpenMac(_ publicKeyHex: String) {
        if start.openMac == publicKeyHex {
            start.openMac = nil
        }
        StartPreference.forgetLeftOpenMac(publicKeyHex, in: productivityConfig.toolbarDefaults)
    }

    func saveLeftOpenMac() {
        if start.hasOpened || start.openMac != nil {
            StartPreference.setLeftOpenMac(start.openMac, in: productivityConfig.toolbarDefaults)
        }
    }

    func clearLeftOpenMac() {
        if start.hasOpened {
            StartPreference.setLeftOpenMac(nil, in: productivityConfig.toolbarDefaults)
        }
    }

    func useUpStart() {
        start.hasOpened = true
        clearLeftOpenMac()
    }

    func skipStart() {
        useUpStart()
        start.isSkipped = true
        let launch = surfaceLaunchCoordinator.inFlightRequest ?? surfaceLaunchCoordinator.awaitingWelcomeRequest
        if let launch, launch.source == .start, let dial = inFlightSurfaceLaunchToken,
           dial.sequence == launch.sequence {
            _ = cancelPendingConnectSynchronously(token: dial.token, reason: "A quick action ended the start.")
        }
    }

    func openAtStart() {
        guard !start.hasOpened else {
            return
        }
        let mac = macAtStart
        start.hasOpened = true
        if isSceneActive {
            clearLeftOpenMac()
        }
        guard let mac, planAccess == .open else {
            return
        }
        _ = submitSurfaceLaunchNonBlocking(
            target: .host(WidgetHostSnapshot.stableHostID(forPublicKeyHex: mac)),
            source: .start
        )
    }

    var macAtStart: String? {
        let leftOpen = StartPreference.leftOpenMac(in: productivityConfig.toolbarDefaults)
        guard let mac = startChoices.firstMac(leftOpen: leftOpen), canStartOpen, !hasSurfaceLaunch,
              pairedHosts.contains(where: { $0.publicKeyHex == mac })
        else {
            return nil
        }
        return mac
    }

    var canStartOpen: Bool {
        !start.isSkipped && operationState == .idle && !connectionState.isConnected
            && pairingEntry == nil && openPage == nil
            && !isModalPresented && pendingWakeAttempt == nil && firstScreen.chosenMac == nil
    }

    private var hasSurfaceLaunch: Bool {
        surfaceLaunchCoordinator.pendingRequest != nil
            || surfaceLaunchCoordinator.inFlightRequest != nil
            || surfaceLaunchCoordinator.awaitingWelcomeRequest != nil
    }

    func waitForRoute(to host: PairedHostRecord) async {
        guard host.tailnetRoute != nil, isRemoteAccessOn, tailnetSettings.hasStoredSignIn else {
            return
        }
        let end = ContinuousClock.now + start.routeWait
        while ContinuousClock.now < end, !Task.isCancelled, isTailnetNodeStarting,
              host.discovered(in: discoveredHosts) == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private var isTailnetNodeStarting: Bool {
        switch tailnetNodeState {
        case .stopped, .starting: true
        case .signedOut, .awaitingLogin, .awaitingApproval, .running, .failed: false
        }
    }
}
