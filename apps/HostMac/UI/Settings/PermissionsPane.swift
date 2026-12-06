import SwiftUI

struct PermissionsPane: View {
    var body: some View {
        KitPage {
            KitSectionHeader(title: "Permissions")
            KitCard {
                KitValueRow(title: "Screen Recording", value: "Shows this Mac")
                KitValueRow(title: "Accessibility", value: "Sends input to this Mac")
            }
            KitFooter(text: "Allow both in System Settings, Privacy & Security.")
        }
    }
}
