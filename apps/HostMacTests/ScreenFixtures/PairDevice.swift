import SwiftUI

enum PairDeviceFixture: View {
    case qrCode
    case manualDetails
    case signInApproval

    var body: some View {
        HostScreenPlaceholder(title: "Pair Device", fixture: "\(self)")
    }
}
