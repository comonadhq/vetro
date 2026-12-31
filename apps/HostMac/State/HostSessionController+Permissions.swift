import Foundation

enum HostPermission: String, CaseIterable, Identifiable, Sendable {
    case screenRecording
    case accessibility
    case localNetwork

    var id: Self {
        self
    }
}

extension HostSessionController {
    func permissionStatus(_ permission: HostPermission) -> HostPermissionStatus {
        switch permission {
        case .screenRecording: screenRecordingPermission
        case .accessibility: accessibilityPermission
        case .localNetwork: sharing.localNetwork.permission
        }
    }

    func permissionStateWord(_ permission: HostPermission) -> String {
        switch permissionStatus(permission) {
        case .unchecked: "Not Checked"
        case .allowed: "Allowed"
        case .someApps: "Some Apps"
        case .notAllowed: "Not Allowed"
        }
    }

    func permissionStep(_ permission: HostPermission) -> HostConnectStep {
        switch permission {
        case .accessibility: .openAccessibility
        case .localNetwork: .openLocalNetwork
        case .screenRecording:
            switch screenAccess {
            case .notAsked: .allowScreenRecording
            case .asked, .allowed: .openScreenRecording
            case .allowedAfterRestart: .restartVetro
            }
        }
    }

    func openSystemSettings(for permission: HostPermission) {
        takePermissionStep(permissionStep(permission))
    }

    func takePermissionStep(_ step: HostConnectStep) {
        switch step {
        case .allowScreenRecording:
            askForTheScreen()
        case .openScreenRecording:
            askForTheScreen()
            openList(of: step)
        case .openAccessibility:
            sharing.setup.hasAskedForControl = true
            accessibilityChecker.requestAccessibility()
            openList(of: step)
        case .restartVetro:
            restartVetro()
        case .openNetworkSettings, .openLocalNetwork, .openLoginItems:
            openList(of: step)
        case .continueSetup, .startSharing, .tryAgain, .startAgain, .pairDevice, .renewTailscale, .retryTailscale,
             .signInToTailscaleAgain, .openAdminConsole:
            break
        }
    }

    private func askForTheScreen() {
        noteScreenRecordingRequest()
        screenRecordingChecker.requestScreenRecording()
    }

    private func openList(of step: HostConnectStep) {
        guard let url = step.settingsURL.flatMap(URL.init(string:)) else {
            return
        }
        sharing.setup.services.stepAside()
        openURL(url)
    }
}
