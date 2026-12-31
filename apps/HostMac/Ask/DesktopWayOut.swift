import AppKit

enum DesktopWayOut: Equatable {
    case talk(String)
    case settings(HostFunction)
    case access(HostPermission)
    case appAccess

    var title: String {
        switch self {
        case let .talk(title): title
        case .settings, .appAccess: "Change…"
        case .access: "Open Settings"
        }
    }
}

extension DesktopAsk {
    func take(_ way: DesktopWayOut, on mac: HostSessionController) async {
        switch way {
        case .talk: await pressMicrophone(on: mac)
        case let .settings(function):
            HostSettingsDoor.main.route = HostSettingsRoute(function)
            HostSettingsDoor.main.open()
        case let .access(permission): mac.openSystemSettings(for: permission)
        case .appAccess: mac.ask.services.panel.bar.page = .appAccess
        }
    }
}
