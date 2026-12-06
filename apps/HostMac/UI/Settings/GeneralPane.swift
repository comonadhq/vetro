import SwiftUI

struct GeneralPane: View {
    let lifecycleStore: HostAppLifecycleStore

    var body: some View {
        KitPage {
            KitSectionHeader(title: "Updates")
            KitCard {
                KitValueRow(title: "Version", value: lifecycleStore.versionDisplayString)
            }
            KitFooter(text: "Check for updates in the menu bar.")
        }
    }
}
