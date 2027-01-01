import CryptoNoise
import SwiftUI
@testable import VetroHost

enum HostScreen: String, CaseIterable, Sendable {
    case setup
    case setupMove = "setup-move"
    case setupScreenWaiting = "setup-screen-waiting"
    case setupScreenRestart = "setup-screen-restart"
    case setupScreenCheck = "setup-screen-check"
    case setupScreenRefused = "setup-screen-refused"
    case setupControl = "setup-control"
    case setupControlWaiting = "setup-control-waiting"
    case setupControlSomeApps = "setup-control-some-apps"
    case setupCodeAsk = "setup-code-ask"
    case setupCode = "setup-code"
    case setupCodeSkipped = "setup-code-skipped"
    case setupCodeRefused = "setup-code-refused"
    case setupTryIt = "setup-try-it"
    case setupWays = "setup-ways"
    case setupWaysReady = "setup-ways-ready"
    case remoteAccess = "remote-access"
    case remoteAccessSignedOut = "remote-access-signed-out"
    case remoteAccessExpiring = "remote-access-expiring"
    case remoteAccessCloudflare = "remote-access-cloudflare"
    case cloudflareSetup = "cloudflare-setup"
    case pairDevice = "pair-device"
    case pairDeviceManual = "pair-device-manual"
    case pairDeviceGuide = "pair-device-guide"
    case pairDeviceGuideManual = "pair-device-guide-manual"
    case pairDeviceApproval = "pair-device-approval"
    case pairDevicePermission = "pair-device-permission"
    case pairDeviceDone = "pair-device-done"
    case pairDeviceBusy = "pair-device-busy"
    case signInApproval = "sign-in-approval"
    case general
    case devices
    case ask
    case askOff = "ask-off"
    case askMicrophone = "ask-microphone"
    case askSkippedApps = "ask-skipped-apps"
    case askAdvanced = "ask-advanced"
    case askAdvancedVoice = "ask-advanced-voice"
    case askAdvancedHighlight = "ask-advanced-highlight"
    case askAssistants = "ask-assistants"
    case askAssistantsFile = "ask-assistants-file"
    case askAdvancedSkills = "ask-advanced-skills"
    case askAdvancedHistory = "ask-advanced-history"
    case approvals
    case approvalsWaiting = "approvals-waiting"
    case approvalsAgentOn = "approvals-agent-on"
    case approvalsAgentPaused = "approvals-agent-paused"
    case approvalsAgentUnreadable = "approvals-agent-unreadable"
    case approvalsAgentSheet = "approvals-agent-sheet"
    case askSheet = "ask-sheet"
    case approvalsAlertsOn = "approvals-alerts-on"
    case biometricReconfirm = "biometric-reconfirm"
    case permissions
    case permissionsSomeApps = "permissions-some-apps"
    case permissionsScreenRefused = "permissions-screen-refused"
    case permissionsShortcutWarning = "permissions-shortcut-warning"
    case menuBar = "menu-bar"
    case menuBarReady = "menu-bar-ready"
    case menuBarOff = "menu-bar-off"
    case menuBarNoDevice = "menu-bar-no-device"
    case menuBarSetup = "menu-bar-setup"
    case menuBarLostSignIn = "menu-bar-lost-sign-in"
    case menuBarSharing = "menu-bar-sharing"
    case menuBarShortcutWarning = "menu-bar-shortcut-warning"
    case menuBarListening = "menu-bar-listening"
    case kitSteps = "kit-steps"
    case kitWays = "kit-ways"
    case kitMoment = "kit-moment"

    @MainActor @ViewBuilder var fixture: some View {
        switch self {
        case .setup: SetupFixture.screen
        case .setupMove: SetupFixture.move
        case .setupScreenWaiting: SetupFixture.screenWaiting
        case .setupScreenRestart: SetupFixture.screenRestart
        case .setupScreenCheck: SetupFixture.screenCheck
        case .setupScreenRefused: SetupFixture.screenRefused
        case .setupControl: SetupFixture.control
        case .setupControlWaiting: SetupFixture.controlWaiting
        case .setupControlSomeApps: SetupFixture.controlSomeApps
        case .setupCodeAsk: SetupFixture.codeAsk
        case .setupCode: SetupFixture.code
        case .setupCodeSkipped: SetupFixture.codeSkipped
        case .setupCodeRefused: SetupFixture.codeRefused
        case .setupTryIt: SetupFixture.tryIt
        case .setupWays: SetupFixture.ways
        case .setupWaysReady: SetupFixture.waysReady
        case .remoteAccess: RemoteAccessFixture.signedIn
        case .remoteAccessSignedOut: RemoteAccessFixture.signedOut
        case .remoteAccessExpiring: RemoteAccessFixture.expiring
        case .remoteAccessCloudflare: RemoteAccessFixture.cloudflareSignedIn
        case .cloudflareSetup:
            CloudflareSetupSheet(
                controller: makeRemoteSetupHost(hostTailnet: nil).listeningForScreens().sharingForScreens(),
                page: .choose
            )
        case .pairDevice: PairDeviceFixture.qrCode
        case .pairDeviceManual: PairDeviceFixture.manualDetails
        case .pairDeviceGuide: PairDeviceFixture.guideQRCode
        case .pairDeviceGuideManual: PairDeviceFixture.guideManualDetails
        case .pairDeviceApproval: PairDeviceFixture.approval
        case .pairDevicePermission: PairDeviceFixture.missingPermission
        case .pairDeviceDone: PairDeviceFixture.paired
        case .pairDeviceBusy: PairDeviceFixture.busy
        case .signInApproval: PairDeviceFixture.signInApproval
        case .general: PaneFixture.general
        case .devices: PaneFixture.devices
        case .ask: PaneFixture.ask
        case .askOff: PaneFixture.askOff
        case .askMicrophone: AskSheetFixture.microphone
        case .askSkippedApps: AskSheetFixture.skippedApps
        case .askAdvanced: AskSheetFixture.advanced(.understanding)
        case .askAdvancedVoice: AskSheetFixture.advanced(.voice)
        case .askAdvancedHighlight: AskSheetFixture.advanced(.highlight)
        case .askAssistants: AskSheetFixture.assistants(.openCode)
        case .askAssistantsFile: AskSheetFixture.assistants(.cursor)
        case .askAdvancedSkills: AskSheetFixture.advanced(.skills)
        case .askAdvancedHistory: AskSheetFixture.advanced(.history)
        case .approvals: PaneFixture.approvals
        case .approvalsWaiting: PaneFixture.approvalsWaiting
        case .approvalsAgentOn: PaneFixture.approvalsAgentOn
        case .approvalsAgentPaused: PaneFixture.approvalsAgentPaused
        case .approvalsAgentUnreadable: PaneFixture.approvalsAgentUnreadable
        case .approvalsAgentSheet: AgentHookSheetFixture()
        case .askSheet: AskConsentSheet(controller: makeRemoteSetupHost(hostTailnet: nil))
        case .approvalsAlertsOn: PaneFixture.approvalsAlertsOn
        case .biometricReconfirm:
            BiometricReconfirmPromptView(
                prompt: BiometricReconfirmPrompt(
                    requestID: UUID(),
                    sessionID: UUID(),
                    peerPublicKey: NoisePrivateKey().publicKey,
                    clientName: "iPhone"
                ),
                openedAt: .now,
                onAllow: { _ in true },
                onDeny: {}
            )
        case .permissions: PaneFixture.permissions
        case .permissionsSomeApps: PaneFixture.permissionsSomeApps
        case .permissionsScreenRefused: PaneFixture.permissionsScreenRefused
        case .permissionsShortcutWarning: PaneFixture.permissionsShortcutWarning
        case .menuBar: MenuBarFixture.idle
        case .menuBarReady: MenuBarFixture.ready
        case .menuBarOff: MenuBarFixture.off
        case .menuBarNoDevice: MenuBarFixture.noDevice
        case .menuBarSetup: MenuBarFixture.setup
        case .menuBarLostSignIn: MenuBarFixture.lostSignIn
        case .menuBarSharing: MenuBarFixture.sharing
        case .menuBarShortcutWarning: MenuBarFixture.shortcutWarning
        case .menuBarListening: MenuBarFixture.listening
        case .kitSteps: KitPartsGallery.steps.frame(width: 480)
        case .kitWays: KitPartsGallery.ways.frame(width: 480)
        case .kitMoment:
            KitPartsGallery.moment
                .frame(width: 480, height: 300)
                .environment(\.vetroOptics, VetroOpticalPolicy(reduceMotion: true))
        }
    }
}

extension HostSessionController {
    func finishedSetupForScreens() -> HostSessionController {
        sharing.setup.isOpen = false
        return self
    }

    func listeningForScreens() -> HostSessionController {
        isHosting = true
        listeningPort = 47800
        return self
    }

    func sharingForScreens() -> HostSessionController {
        sharing.wish = .on
        sharing.devices = .loaded(count: 1)
        return finishedSetupForScreens()
    }
}
