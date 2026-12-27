import Foundation

enum HostConnectStep: Equatable, Sendable {
    case openSetup
    case startSharing
    case tryAgain
    case startAgain
    case pairDevice
    case openNetworkSettings
    case openScreenRecording
    case openAccessibility
    case openLoginItems

    var title: String {
        switch self {
        case .openSetup: "Open Setup"
        case .startSharing: "Start Sharing"
        case .tryAgain: "Try Again"
        case .startAgain: "Start Again"
        case .pairDevice: "Pair Device"
        case .openNetworkSettings: "Open Network Settings"
        case .openScreenRecording, .openAccessibility: "Open System Settings"
        case .openLoginItems: "Open Login Items"
        }
    }

    var settingsURL: String? {
        switch self {
        case .openNetworkSettings: "x-apple.systempreferences:com.apple.Network-Settings.extension"
        case .openScreenRecording: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .openAccessibility: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .openLoginItems: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        case .openSetup, .startSharing, .tryAgain, .startAgain, .pairDevice: nil
        }
    }
}

enum HostConnectTone: Equatable, Sendable {
    case ready
    case limited
    case blocked
}

struct HostConnectStatus: Equatable, Sendable {
    let line: String
    let step: HostConnectStep?
    let tone: HostConnectTone

    private static func ready(_ line: String) -> Self {
        Self(line: line, step: nil, tone: .ready)
    }

    private static func limited(_ line: String, _ step: HostConnectStep?) -> Self {
        Self(line: line, step: step, tone: .limited)
    }

    private static func blocked(_ line: String, _ step: HostConnectStep?) -> Self {
        Self(line: line, step: step, tone: .blocked)
    }
}

enum AccessibilityGap: Equatable, Sendable {
    case noApp(asksPerApp: Bool)
    case someApps

    var line: String {
        switch self {
        case .noApp:
            "A phone can connect, but it can only watch. \(steps)"
        case .someApps:
            "Vetro can control only some apps. \(steps)"
        }
    }

    var steps: String {
        switch self {
        case .noApp(asksPerApp: false):
            "Allow Accessibility."
        case .noApp(asksPerApp: true), .someApps:
            "In System & App Protection Override, remove Vetro for Mac if it is there. "
                + "Then add it and choose Override System Protections."
        }
    }
}

struct HostConnectStatusInput: Equatable, Sendable {
    var wish = SharingWish.on
    var devices = PairedDeviceList.loaded(count: 1)
    var isPairing = false
    var isUpdating = false
    var isListening = true
    var isStarting = false
    var hasNetwork = true
    var needsScreenRecording = false
    var accessibilityGap: AccessibilityGap?
    var needsLoginItemApproval = false
    var isViewOnly = false
    var hasRemoteRoute = false
    var connectedPhone: String?
}

extension HostConnectStatus {
    init(_ input: HostConnectStatusInput) {
        self = Self.blockedStatus(input) ?? Self.listeningStatus(input)
    }

    private static func blockedStatus(_ input: HostConnectStatusInput) -> Self? {
        if input.isUpdating {
            return blocked("A phone cannot connect while Vetro updates. Wait 2 minutes.", nil)
        }
        guard input.connectedPhone == nil else {
            return nil
        }
        switch input.wish {
        case .notSet where !input.isListening:
            return blocked("A phone cannot connect. Finish the setup.", .openSetup)
        case .off:
            return blocked("A phone cannot connect, because sharing is off. Start sharing.", .startSharing)
        case .notSet, .on:
            break
        }
        if let status = devicesStatus(input) {
            return status
        }
        if !input.hasNetwork {
            return blocked(
                "A phone cannot connect, because this Mac has no network. Connect it to a network.",
                .openNetworkSettings
            )
        }
        if !input.isListening {
            return input.isStarting || input.devices == .unread
                ? blocked("A phone cannot connect yet. Wait 10 seconds.", nil)
                : blocked("A phone cannot connect, because sharing did not start. Try again.", .tryAgain)
        }
        return nil
    }

    private static func devicesStatus(_ input: HostConnectStatusInput) -> Self? {
        switch input.devices {
        case .unreadable:
            blocked("A phone cannot connect, because Vetro cannot read the Keychain. Try again.", .tryAgain)
        case .savedByANewerVersion:
            blocked(
                "A phone cannot connect, because a newer Vetro saved the keys of this Mac. Update Vetro for Mac.",
                nil
            )
        case .keyMissing:
            blocked(
                "A phone cannot connect, because the Keychain does not have the key of Vetro now. "
                    + "Restart this Mac. If this line stays, start again.",
                .startAgain
            )
        case .loaded(count: 0) where input.isPairing && input.isListening:
            blocked("A phone cannot connect yet. Scan the code in Pair Device.", nil)
        case .loaded(count: 0):
            blocked("A phone cannot connect, because no phone is paired. Pair a device.", .pairDevice)
        case .unread, .loaded:
            nil
        }
    }

    static func missingPermission(_ input: HostConnectStatusInput) -> Self? {
        if input.needsScreenRecording {
            return limited("A phone can connect, but it gets no picture. Allow Screen Recording.", .openScreenRecording)
        }
        if let gap = input.accessibilityGap {
            return limited(gap.line, .openAccessibility)
        }
        return nil
    }

    private static func listeningStatus(_ input: HostConnectStatusInput) -> Self {
        if let missing = missingPermission(input) {
            return missing
        }
        if let phone = input.connectedPhone {
            return ready("\(phone) is connected.")
        }
        if input.wish == .notSet {
            return limited("A phone can connect only until Vetro closes. Finish the setup.", .openSetup)
        }
        if input.needsLoginItemApproval {
            return limited(
                "A phone can connect, but not after a restart. Allow Vetro for Mac in Login Items.",
                .openLoginItems
            )
        }
        if input.isViewOnly {
            return limited("A phone can connect, but it can only watch. View-Only is on.", nil)
        }
        return ready(input.hasRemoteRoute ? "A phone can connect." : "A phone can connect on this network.")
    }
}

extension HostSessionController {
    var missingPermission: HostConnectStatus? {
        HostConnectStatus.missingPermission(connectStatusInput(needsLoginItemApproval: false))
    }

    var accessibilityGap: AccessibilityGap? {
        switch accessibilityPermission {
        case .notAllowed: .noApp(asksPerApp: accessibilityChecker.asksPerApp)
        case .someApps: .someApps
        case .unchecked, .allowed: nil
        }
    }

    var busyPairingLine: String? {
        guard activeSessionID != nil else {
            return nil
        }
        return "\(activePeerName ?? "A device") controls this Mac. End its Session before you pair another device."
    }

    func connectStatus(needsLoginItemApproval: Bool) -> HostConnectStatus {
        HostConnectStatus(connectStatusInput(needsLoginItemApproval: needsLoginItemApproval))
    }

    func requestPermission(for step: HostConnectStep) {
        switch step {
        case .openScreenRecording:
            noteScreenRecordingRequest()
            screenRecordingChecker.requestScreenRecording()
        case .openAccessibility: accessibilityChecker.requestAccessibility()
        case .openSetup, .startSharing, .tryAgain, .startAgain, .pairDevice, .openNetworkSettings, .openLoginItems:
            break
        }
    }

    private func connectStatusInput(needsLoginItemApproval: Bool) -> HostConnectStatusInput {
        HostConnectStatusInput(
            wish: sharing.wish,
            devices: shownDevices,
            isPairing: sharing.setupWork.contains(.pairing),
            isUpdating: remoteUpdate.isRelaunchCommitted,
            isListening: isHosting,
            isStarting: sharing.isStarting,
            hasNetwork: sharing.hasNetwork,
            needsScreenRecording: screenRecordingPermission == .notAllowed,
            accessibilityGap: accessibilityGap,
            needsLoginItemApproval: needsLoginItemApproval,
            isViewOnly: isViewOnly,
            hasRemoteRoute: tailscaleRoute != nil || cloudflareState.activeRoute != nil,
            connectedPhone: activePeerName
        )
    }
}
