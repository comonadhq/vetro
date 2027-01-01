import CoreProtocol
import Foundation
import UIKit

struct SentDeviceDisplay: Equatable, Sendable {
    let request: VirtualDisplayRequest
    let textSize: MacTextSize
}

struct ClientDeviceDisplay: Equatable, Sendable {
    var choice = DeviceDisplayChoice.firstUse(isPad: false)
    var fit: DisplayFit?
    var sent: SentDeviceDisplay?
    var accepted: SentDeviceDisplay?
    var vetroDisplayID: UInt32?
    var isFirstRequestDue = false
    var isWaitingForDrop = false
    var isOnly = false
    var blackScreens = ClientBlackScreens()
    var fitting = FitState.idle
    var roomierSize: MacTextSize?

    var textSize: MacTextSize {
        roomierSize ?? choice.textSize
    }

    var wantedRequest: VirtualDisplayRequest? {
        fit?.request(for: textSize)
    }

    func automaticRequest(isShown: Bool) -> VirtualDisplayRequest? {
        guard isShown || isFirstRequestDue, wantedRequest != sent?.request else {
            return nil
        }
        return wantedRequest
    }
}

extension WorkspaceStore {
    var isVetroDisplayOn: Bool {
        switch deviceDisplay.fitting {
        case .findingWindow, .makingDisplay, .bringingWindow: return true
        case .goingBack: return false
        case .idle, .fitted: break
        }
        if case let .configureVirtualDisplay(request) = displayFocusState.pendingRequestKind {
            return request != nil
        }
        return isVirtualDisplayActive || hasVetroDisplay
    }

    var hasVetroDisplay: Bool {
        guard case let .connected(_, displays, _) = connectionState else {
            return false
        }
        return displays.contains { $0.id == deviceDisplay.vetroDisplayID }
    }

    var hasMacDisplay: Bool {
        guard case let .connected(_, displays, _) = connectionState else {
            return true
        }
        return !displays.isEmpty && unavailableSurfaceReason != .noDisplays
    }

    var hasDisplayBesideVetro: Bool {
        guard case let .connected(_, displays, _) = connectionState else {
            return true
        }
        return displays.contains { $0.id != deviceDisplay.vetroDisplayID }
    }

    var mayHaveVetroDisplay: Bool {
        deviceDisplay.sent != nil || isVirtualDisplayActive || hasVetroDisplay
    }

    var isOnlyThisDisplayOn: Bool {
        if case let .onlyThisDisplay(isOn) = displayFocusState.pendingRequestKind {
            return isOn
        }
        return deviceDisplay.isOnly
    }

    var offersOnlyThisDisplay: Bool {
        negotiatedProtocolFeatures?.contains(.onlyThisDisplay) == true
    }

    func setOnlyThisDisplay(isOn: Bool) async {
        guard offersOnlyThisDisplay, displayFocusState.pendingRequestID == nil,
              block(of: .onlyThisDisplay) == nil
        else {
            return
        }
        let requestID = UUID()
        await sendSurfaceRequest(
            .setOnlyThisDisplay(requestID: requestID, isOn: isOn),
            requestID: requestID,
            kind: .onlyThisDisplay(isOn),
            releaseHeldInputs: true
        )
    }

    func shownName(of display: DisplayDescriptor) -> String {
        display.id == deviceDisplay.vetroDisplayID ? String(localized: "Vetro Display") : display.name
    }

    var canRequestDeviceDisplay: Bool {
        canMutateVirtualDisplay && isSceneActive && blockOfTheWholeMac == nil
    }

    func loadDeviceDisplayChoice(isPad: Bool = UIDevice.current.userInterfaceIdiom == .pad) {
        let saved = activeConnectedHostPublicKeyHex.flatMap {
            DeviceDisplayPreference.load(hostKey: $0, from: productivityConfig.toolbarDefaults)
        }
        deviceDisplay.choice = saved ?? .firstUse(isPad: isPad)
        deviceDisplay.isFirstRequestDue = deviceDisplay.choice.isOn
        settleDeviceDisplay()
    }

    func displayFitChanged(to fit: DisplayFit) {
        deviceDisplay.fit = fit
        settleDeviceDisplay()
    }

    func settleDeviceDisplay() {
        deviceDisplayTask?.cancel()
        let pause = productivityConfig.displaySettleTime
        deviceDisplayTask = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard let self, !Task.isCancelled else {
                return
            }
            deviceDisplayTask = nil
            await requestDeviceDisplayIfNeeded()
        }
    }

    func setVetroDisplay(isOn: Bool) async {
        guard isOn else {
            saveDeviceDisplayChoice { $0.isOn = false }
            deviceDisplay.isFirstRequestDue = false
            if mayHaveVetroDisplay {
                await requestVetroDisplay(nil)
            }
            return
        }
        if let request = deviceDisplay.wantedRequest {
            await requestVetroDisplay(request)
        }
    }

    func chooseMacTextSize(_ size: MacTextSize) async {
        deviceDisplay.roomierSize = nil
        saveDeviceDisplayChoice { $0.textSize = size }
        await requestDeviceDisplayIfNeeded()
    }

    func vetroDisplayAppeared(_ displayID: UInt32) {
        deviceDisplay.vetroDisplayID = displayID
        if displayFocusState.pendingRequestKind != .configureVirtualDisplay(nil) {
            saveDeviceDisplayChoice { $0.isOn = true }
        }
    }

    func vetroDisplayAnswered(rejection: SurfaceRejectionReason?) {
        switch rejection {
        case nil:
            deviceDisplay.accepted = deviceDisplay.sent
        case .virtualDisplayUnavailable where !isVirtualDisplayActive:
            saveDeviceDisplayChoice { $0.isOn = false }
        case .some:
            restoreAcceptedTextSize()
        }
    }

    private func restoreAcceptedTextSize() {
        guard let accepted = deviceDisplay.accepted, accepted.textSize != deviceDisplay.textSize else {
            return
        }
        if deviceDisplay.roomierSize == nil {
            saveDeviceDisplayChoice { $0.textSize = accepted.textSize }
        } else {
            deviceDisplay.roomierSize = accepted.textSize
        }
        deviceDisplay.sent = accepted
    }

    func resetDeviceDisplayForSessionEnd() {
        deviceDisplayTask?.cancel()
        deviceDisplayTask = nil
        if let plan = deviceDisplay.fitting.planWithTemporaryView {
            restoreView(of: plan)
        }
        deviceDisplay = ClientDeviceDisplay(choice: deviceDisplay.choice, fit: deviceDisplay.fit)
    }

    private func requestDeviceDisplayIfNeeded() async {
        deviceDisplay.isWaitingForDrop = false
        guard canRequestDeviceDisplay, displayFocusState.pendingRequestID == nil, firstScreen.wanted == nil,
              let request = deviceDisplay.automaticRequest(isShown: isVirtualDisplayActive)
        else {
            return
        }
        guard dragLock != .locked else {
            deviceDisplay.isWaitingForDrop = true
            return
        }
        if !isVirtualDisplayActive {
            switch deviceDisplay.fitting {
            case .makingDisplay: break
            case .idle, .fitted: return bringWindowToSavedDisplay()
            case .findingWindow, .bringingWindow, .goingBack: return
            }
        }
        await requestVetroDisplay(request, keepsNotice: true)
    }

    func requestVetroDisplay(_ request: VirtualDisplayRequest?, keepsNotice: Bool = false) async {
        guard connectionState.isConnected else {
            return
        }
        deviceDisplay.sent = request.map { SentDeviceDisplay(request: $0, textSize: deviceDisplay.textSize) }
        let requestID = UUID()
        await sendSurfaceRequest(
            .configureVirtualDisplay(requestID: requestID, request: request),
            requestID: requestID,
            kind: .configureVirtualDisplay(request),
            releaseHeldInputs: true,
            keepsNotice: keepsNotice
        )
    }

    private func saveDeviceDisplayChoice(_ change: (inout DeviceDisplayChoice) -> Void) {
        let previous = deviceDisplay.choice
        change(&deviceDisplay.choice)
        guard deviceDisplay.choice != previous, let hostKey = activeConnectedHostPublicKeyHex else {
            return
        }
        DeviceDisplayPreference.save(deviceDisplay.choice, hostKey: hostKey, to: productivityConfig.toolbarDefaults)
    }
}
