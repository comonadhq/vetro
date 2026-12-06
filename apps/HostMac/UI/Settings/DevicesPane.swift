import SwiftUI

struct DevicesPane: View {
    let controller: HostSessionController

    var body: some View {
        KitPage {
            KitSectionHeader(title: "Paired Devices")
            KitCard {
                KitValueRow(title: "Paired Devices", value: "\(controller.pairedPeers.count)")
            }
            KitFooter(text: "Revoke a device in the menu bar.")
        }
    }
}
