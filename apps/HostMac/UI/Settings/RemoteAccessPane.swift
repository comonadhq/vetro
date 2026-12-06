import SwiftUI

struct RemoteAccessPane: View {
    let controller: HostSessionController

    var body: some View {
        RemoteSetupView(controller: controller)
            .frame(maxWidth: .infinity)
            .background(KitPalette.standard.canvas.color)
    }
}
