import SwiftUI

private let palette = KitPalette.standard

struct PhoneAsksCard: View {
    let name: String
    let approval: DesktopPreferences.Approval

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "\(name) wants to talk to Ask Vetro.")
                    .kitType(.question)
                    .foregroundStyle(palette.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: "Only words come to this Mac. \(DesktopPreferences.Approval.every.promise)")
                    .foregroundStyle(palette.textSecondary.color)
                if approval != .every {
                    Text(verbatim: "When you ask on this Mac: \(approval.promise)")
                        .foregroundStyle(palette.textSecondary.color)
                }
            }
            AskFacts()
        }
        .accessibilityIdentifier("ask.phoneAsks")
    }
}

struct PhoneAsksButtons: View {
    let mac: HostSessionController
    let ear: PhoneEar

    var body: some View {
        HStack(spacing: 10) {
            Spacer()
            Button("Not Now") {
                ear.end(.stopped)
                mac.ask.services.panel.close()
            }
            .buttonStyle(.kit())
            .keyboardShortcut(.cancelAction)
            Button("Turn On and Talk") { ear.turnOn(by: DesktopHand(), on: mac) }
                .buttonStyle(.kit(.consent))
                .accessibilityIdentifier("ask.turnOnForPhone")
        }
    }
}
