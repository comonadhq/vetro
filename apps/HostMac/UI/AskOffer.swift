import SwiftUI

struct AskOfferCard: View {
    let mac: HostSessionController

    var body: some View {
        #if VETRO_WORD_LINE
            if let ear = mac.ask.services.phones.asking {
                PhoneAsksCard(name: ear.name, approval: mac.ask.services.preferences.approval)
            } else {
                DesktopTurnOnCard(mac: mac)
            }
        #else
            DesktopTurnOnCard(mac: mac)
        #endif
    }
}

struct AskOfferButtons: View {
    let mac: HostSessionController

    var body: some View {
        #if VETRO_WORD_LINE
            if let ear = mac.ask.services.phones.asking {
                PhoneAsksButtons(mac: mac, ear: ear)
            } else {
                DesktopTurnOnButtons(mac: mac)
            }
        #else
            DesktopTurnOnButtons(mac: mac)
        #endif
    }
}
