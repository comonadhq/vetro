import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class HostSettingsDoor {
    static let main = HostSettingsDoor()

    var route = HostSettingsRoute.remoteAccess
    @ObservationIgnored fileprivate var openWindow: (@MainActor () -> Void)?

    func open() {
        openWindow?()
        NSApplication.shared.activate()
    }
}

struct HostMenuBarLabel: View {
    let controller: HostSessionController
    let door: HostSettingsDoor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        mark
            .onChange(of: door.route, initial: true) {
                door.openWindow = { openWindow(id: HostSettingsView.windowID) }
            }
    }

    @ViewBuilder private var mark: some View {
        switch controller.menuSign {
        case .sharing:
            Label("Vetro for Mac", systemImage: "record.circle.fill")
        case .needsOwner:
            Image(nsImage: HostMenuMark.needsOwner).accessibilityLabel("Vetro for Mac, needs you")
        case .normal:
            Image(nsImage: HostMenuMark.normal).accessibilityLabel("Vetro for Mac")
        }
    }
}
