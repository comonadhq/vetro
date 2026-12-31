import Foundation

enum HostConnectStep: Equatable, Sendable {
    case continueSetup
    case startSharing
    case tryAgain
    case startAgain
    case pairDevice
    case openNetworkSettings
    case openLocalNetwork
    case allowScreenRecording
    case openScreenRecording
    case checkScreen
    case askForScreenAgain
    case restartVetro
    case openAccessibility
    case openLoginItems
    case renewTailscale
    case retryTailscale
    case signInToTailscaleAgain
    case openAdminConsole

    var title: String {
        switch self {
        case .continueSetup: "Continue Setup"
        case .startSharing: "Start Sharing"
        case .tryAgain, .retryTailscale: "Try Again"
        case .startAgain: "Start Again"
        case .pairDevice: "Pair Device"
        case .openNetworkSettings: "Open Network Settings"
        case .openLocalNetwork: "Open Local Network"
        case .allowScreenRecording: "Allow Screen Recording"
        case .openScreenRecording, .openAccessibility: "Open System Settings"
        case .checkScreen: "Check Now"
        case .askForScreenAgain: "Ask Again"
        case .restartVetro: "Restart Vetro"
        case .openLoginItems: "Open Login Items"
        case .renewTailscale: "Renew Sign-In"
        case .signInToTailscaleAgain: "Sign In Again"
        case .openAdminConsole: "Open Admin Console"
        }
    }

    var settingsURL: String? {
        switch self {
        case .openNetworkSettings: "x-apple.systempreferences:com.apple.Network-Settings.extension"
        case .openLocalNetwork:
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork"
        case .openScreenRecording:
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture"
        case .openAccessibility: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .openLoginItems: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        case .continueSetup, .startSharing, .tryAgain, .startAgain, .pairDevice, .allowScreenRecording, .checkScreen,
             .askForScreenAgain, .restartVetro, .renewTailscale, .retryTailscale, .signInToTailscaleAgain,
             .openAdminConsole: nil
        }
    }
}

enum HostMenuSign: Equatable, Sendable {
    case normal
    case sharing
    case needsOwner
}

enum HostConnectTone: Equatable, Sendable {
    case ready
    case limited
    case blocked
}

struct HostConnectStatus: Equatable, Sendable {
    let line: String
    let detail: String?
    let step: HostConnectStep?
    let tone: HostConnectTone

    private static func ready(_ line: String) -> Self {
        Self(line: line, detail: nil, step: nil, tone: .ready)
    }

    private static func limited(_ line: String, _ step: HostConnectStep?, detail: String? = nil) -> Self {
        Self(line: line, detail: detail, step: step, tone: .limited)
    }

    private static func blocked(_ line: String, _ step: HostConnectStep?, detail: String? = nil) -> Self {
        Self(line: line, detail: detail, step: step, tone: .blocked)
    }
}

enum AccessibilityGap: Equatable, Sendable {
    case noApp(asksPerApp: Bool)
    case someApps

    var line: String {
        switch self {
        case .noApp: "A phone can connect, but it can only watch."
        case .someApps: "A phone can connect, but control only some apps."
        }
    }

    var limit: String {
        switch self {
        case .noApp: "A phone can only watch."
        case .someApps: "Vetro can control only some apps."
        }
    }

    var steps: String {
        switch self {
        case .noApp(asksPerApp: false):
            "Switch on Vetro for Mac in the Accessibility list."
        case .noApp(asksPerApp: true):
            "In System & App Protection Override, add Vetro for Mac and choose Override System Protections."
        case .someApps:
            "In System & App Protection Override, remove Vetro for Mac. Then add it again and choose "
                + "Override System Protections."
        }
    }
}

enum HostTailscaleReach: Equatable, Sendable {
    case none
    case works
    case endsSoon(daysLeft: Int)
    case ended
    case noAnswer
    case stopped
    case unreadable
    case waitsForTheOwner

    var isAtRisk: Bool {
        switch self {
        case .none, .works: false
        case .endsSoon, .ended, .noAnswer, .stopped, .unreadable, .waitsForTheOwner: true
        }
    }
}

struct HostConnectStatusInput: Equatable, Sendable {
    var wish = SharingWish.on
    var isSetupOpen = false
    var devices = PairedDeviceList.loaded(count: 1)
    var isPairing = false
    var isUpdating = false
    var isListening = true
    var isStarting = false
    var hasNetwork = true
    var isLocalNetworkRefused = false
    var screen = HostScreenAccess.switchOn
    var accessibilityGap: AccessibilityGap?
    var needsLoginItemApproval = false
    var isViewOnly = false
    var tailscale = HostTailscaleReach.none
    var hasTunnel = false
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
            return blocked("A phone cannot connect. Finish the setup.", .continueSetup)
        case .off:
            return blocked("A phone cannot connect. Sharing is off.", .startSharing)
        case .notSet, .on:
            break
        }
        if let status = devicesStatus(input) {
            return status
        }
        if !input.hasNetwork {
            return blocked("A phone cannot connect. This Mac has no network.", .openNetworkSettings)
        }
        if !input.isListening {
            return input.isStarting || input.devices == .unread
                ? blocked("A phone cannot connect yet. Wait 10 seconds.", nil)
                : blocked("A phone cannot connect. Sharing did not start.", .tryAgain)
        }
        return nil
    }

    private static func devicesStatus(_ input: HostConnectStatusInput) -> Self? {
        switch input.devices {
        case .unreadable:
            blocked("A phone cannot connect. Vetro cannot read the Keychain.", .tryAgain)
        case .savedByANewerVersion:
            blocked(
                "A phone cannot connect. Update Vetro for Mac.",
                nil,
                detail: "A newer Vetro saved the keys of this Mac."
            )
        case .keyMissing:
            blocked(
                "A phone cannot connect. The key of Vetro is missing.",
                .startAgain,
                detail: "Restart this Mac. If this line stays, start again."
            )
        case .loaded(count: 0) where input.isSetupOpen:
            blocked("A phone cannot connect yet. Finish the setup.", .continueSetup)
        case .loaded(count: 0) where input.isPairing && input.isListening:
            blocked("A phone cannot connect yet. Scan the code in Pair Device.", nil)
        case .loaded(count: 0):
            blocked("A phone cannot connect. No phone is paired.", .pairDevice)
        case .unread, .loaded:
            nil
        }
    }

    static func missingPermission(_ input: HostConnectStatusInput) -> Self? {
        if let missing = missingScreen(input.screen) {
            return missing
        }
        if let gap = input.accessibilityGap {
            return limited(gap.line, .openAccessibility, detail: gap.steps)
        }
        return nil
    }

    private static func missingScreen(_ access: HostScreenAccess) -> Self? {
        let line = "A phone can connect, but it gets no picture."
        return switch access {
        case .notChecked, .switchOn, .works:
            nil
        case .switchOff(.notAsked):
            limited(
                line,
                .allowScreenRecording,
                detail: "Allow Vetro for Mac in Screen & System Audio Recording. macOS asks you first."
            )
        case .switchOff(.asked):
            limited(
                line,
                .openScreenRecording,
                detail: "Switch on Vetro for Mac in Screen & System Audio Recording, then choose Quit & Reopen."
            )
        case .switchOff(.allowedAfterRestart):
            limited(line, .restartVetro, detail: "macOS gives Vetro the screen after a restart of Vetro.")
        case .asking:
            limited(
                line,
                nil,
                detail: "This Mac shows a question. If it asks about Vetro and this screen, choose Allow."
            )
        case .refused:
            limited(line, .askForScreenAgain, detail: "macOS asked about the screen and got no Allow.")
        }
    }

    private static func listeningStatus(_ input: HostConnectStatusInput) -> Self {
        if input.isSetupOpen, input.wish != .notSet, input.connectedPhone == nil {
            return limited("A phone can connect. Finish the setup.", .continueSetup)
        }
        if let missing = missingPermission(input) {
            return missing
        }
        if let phone = input.connectedPhone {
            return ready("\(phone) is connected.")
        }
        if input.wish == .notSet {
            return limited("A phone can connect until Vetro closes. Finish the setup.", .continueSetup)
        }
        if input.isLocalNetworkRefused {
            return limited(
                "A phone cannot find this Mac on Wi-Fi.",
                .openLocalNetwork,
                detail: "Allow Local Network for Vetro for Mac."
            )
        }
        if input.needsLoginItemApproval {
            return limited(
                "A phone can connect, but not after a restart.",
                .openLoginItems,
                detail: "Allow Vetro for Mac in Login Items."
            )
        }
        if input.isViewOnly, !input.tailscale.isAtRisk {
            return limited("A phone can connect, but it can only watch.", nil, detail: "View-Only is on.")
        }
        return reachStatus(input)
    }

    private static func reachStatus(_ input: HostConnectStatusInput) -> Self {
        let onlyHere = "A phone can connect only on this network."
        let anywhere = "A phone can connect from anywhere."
        func lost(_ detail: String, _ step: HostConnectStep) -> Self {
            input.hasTunnel
                ? limited(anywhere, step, detail: "It uses only Cloudflare. \(detail)")
                : limited(onlyHere, step, detail: detail)
        }
        return switch input.tailscale {
        case .none:
            ready(input.hasTunnel ? anywhere : "A phone can connect on this network.")
        case .works:
            ready(anywhere)
        case let .endsSoon(daysLeft):
            limited(
                anywhere,
                .openAdminConsole,
                detail: "Your Tailscale sign-in ends in \(daysLeft == 1 ? "1 day" : "\(daysLeft) days")."
            )
        case .ended:
            lost("Your Tailscale sign-in ended.", .renewTailscale)
        case .noAnswer:
            lost("Tailscale does not answer. Check the internet connection.", .retryTailscale)
        case .stopped:
            lost("Tailscale stopped on this Mac.", .retryTailscale)
        case .unreadable:
            lost("Vetro cannot read its Tailscale sign-in.", .signInToTailscaleAgain)
        case .waitsForTheOwner:
            lost("The owner of your Tailscale network must allow this Mac.", .openAdminConsole)
        }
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

    var menuSign: HostMenuSign {
        if isSharingBadgeVisible, isCaptureActive || screenRecordingPermission != .notAllowed {
            return .sharing
        }
        return isSharingBadgeVisible || needsOwnerInTheMenuBar ? .needsOwner : .normal
    }

    var needsOwnerInTheMenuBar: Bool {
        let hasNoPicture = hasPairedPhone && screenRecordingPermission == .notAllowed
        return sharing.wish == .on && (tailscaleReach.isAtRisk || hasNoPicture)
    }

    var tailscaleReach: HostTailscaleReach {
        guard tailnetSettings.hasStoredSignIn else {
            return .none
        }
        switch remoteSetup.nodeState {
        case .running:
            guard tailscaleRoute != nil else {
                return .none
            }
            return remoteSetupExpiryHint.map { .endsSoon(daysLeft: $0.daysLeft) } ?? .works
        case .signedOut(.keyExpired), .awaitingLogin(_, reason: .keyExpired):
            return .ended
        case .failed(.controlUnreachable):
            return .noAnswer
        case .failed(.library):
            return .stopped
        case .failed(.stateUnreadable):
            return .unreadable
        case .awaitingApproval:
            return .waitsForTheOwner
        case .stopped where remoteSetup.isStoppedByTheOwner:
            return .stopped
        case .stopped, .starting:
            return remoteSetup.hasStalled ? .noAnswer : .none
        case .signedOut(.notSignedIn), .awaitingLogin(_, reason: .notSignedIn):
            return .none
        }
    }

    private func connectStatusInput(needsLoginItemApproval: Bool) -> HostConnectStatusInput {
        HostConnectStatusInput(
            wish: sharing.wish,
            isSetupOpen: sharing.setup.isOpen,
            devices: shownDevices,
            isPairing: sharing.setupWork.contains(.pairing),
            isUpdating: remoteUpdate.isRelaunchCommitted,
            isListening: isHosting,
            isStarting: sharing.isStarting,
            hasNetwork: sharing.hasNetwork,
            isLocalNetworkRefused: sharing.localNetwork == .refused,
            screen: sharing.screen,
            accessibilityGap: accessibilityGap,
            needsLoginItemApproval: needsLoginItemApproval,
            isViewOnly: isViewOnly,
            tailscale: tailscaleReach,
            hasTunnel: cloudflareState.activeRoute != nil,
            connectedPhone: activePeerName
        )
    }
}
