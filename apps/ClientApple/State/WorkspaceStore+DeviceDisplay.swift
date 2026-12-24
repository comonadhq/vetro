import CoreProtocol
import Foundation
import UIKit

struct AcceptedDeviceDisplay: Equatable, Sendable {
    let request: VirtualDisplayRequest
    let textSize: MacTextSize
}

struct ClientDeviceDisplay: Equatable, Sendable {
    var choice = DeviceDisplayChoice.firstUse(isPad: false)
    var fit: DisplayFit?
    var sentRequest: VirtualDisplayRequest?
    var accepted: AcceptedDeviceDisplay?
    var vetroDisplayID: UInt32?
    var isFirstRequestDue = false

    var wantedRequest: VirtualDisplayRequest? {
        fit?.request(for: choice.textSize)
    }

    func automaticRequest(isShown: Bool) -> VirtualDisplayRequest? {
        guard isShown || isFirstRequestDue, wantedRequest != sentRequest else {
            return nil
        }
        return wantedRequest
    }
}

extension WorkspaceStore {
    var isVetroDisplayOn: Bool {
        if case let .configureVirtualDisplay(request) = displayFocusState.pendingRequestKind {
            return request != nil
        }
        guard case let .connected(_, displays, _) = connectionState else {
            return false
        }
        return isVirtualDisplayActive || displays.contains { $0.id == deviceDisplay.vetroDisplayID }
    }

    func shownName(of display: DisplayDescriptor) -> String {
        display.id == deviceDisplay.vetroDisplayID ? String(localized: "Vetro Display") : display.name
    }

    var canRequestDeviceDisplay: Bool {
        canMutateVirtualDisplay && isSceneActive && [nil, .passwordField].contains(inputBlockReason)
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
            await requestVetroDisplay(nil)
            return
        }
        if let request = deviceDisplay.wantedRequest {
            await requestVetroDisplay(request)
        }
    }

    func chooseMacTextSize(_ size: MacTextSize) async {
        saveDeviceDisplayChoice { $0.textSize = size }
        await requestDeviceDisplayIfNeeded()
    }

    func vetroDisplayAppeared(_ displayID: UInt32) {
        deviceDisplay.vetroDisplayID = displayID
        if displayFocusState.pendingRequestKind != .configureVirtualDisplay(nil) {
            saveDeviceDisplayChoice { $0.isOn = true }
        }
    }

    func vetroDisplayAnswered(_ request: VirtualDisplayRequest, rejection: SurfaceRejectionReason?) {
        switch rejection {
        case nil:
            deviceDisplay.accepted = AcceptedDeviceDisplay(request: request, textSize: deviceDisplay.choice.textSize)
        case .virtualDisplayUnavailable where !isVirtualDisplayActive:
            saveDeviceDisplayChoice { $0.isOn = false }
        case .modeApplyRejected:
            restoreAcceptedTextSize()
        default:
            break
        }
    }

    private func restoreAcceptedTextSize() {
        guard let accepted = deviceDisplay.accepted, accepted.textSize != deviceDisplay.choice.textSize else {
            return
        }
        saveDeviceDisplayChoice { $0.textSize = accepted.textSize }
        deviceDisplay.sentRequest = accepted.request
    }

    func resetDeviceDisplayForSessionEnd() {
        deviceDisplayTask?.cancel()
        deviceDisplayTask = nil
        deviceDisplay = ClientDeviceDisplay(choice: deviceDisplay.choice, fit: deviceDisplay.fit)
    }

    private func requestDeviceDisplayIfNeeded() async {
        guard canRequestDeviceDisplay, displayFocusState.pendingRequestID == nil,
              let request = deviceDisplay.automaticRequest(isShown: isVirtualDisplayActive)
        else {
            return
        }
        await requestVetroDisplay(request)
    }

    private func requestVetroDisplay(_ request: VirtualDisplayRequest?) async {
        guard connectionState.isConnected else {
            return
        }
        deviceDisplay.sentRequest = request
        let requestID = UUID()
        await sendSurfaceRequest(
            .configureVirtualDisplay(requestID: requestID, request: request),
            requestID: requestID,
            kind: .configureVirtualDisplay(request),
            releaseHeldInputs: true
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
