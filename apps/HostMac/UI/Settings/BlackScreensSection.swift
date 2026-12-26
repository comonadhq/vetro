import SwiftUI

extension HostSessionController {
    var missingFunctions: [HostFunction] {
        (offersBlackScreens ? [] : [.blackScreens])
            + (alerts.services.sender.route == .notInThisBuild ? [.phoneAlerts] : [])
    }
}

struct BlackScreensSection: View {
    let controller: HostSessionController

    var body: some View {
        KitCard {
            KitRow(title: HostFunction.blackScreens.title) {
                Toggle(
                    HostFunction.blackScreens.title,
                    isOn: Binding(
                        get: { controller.sharing.startsWithBlackScreens },
                        set: { controller.setStartsWithBlackScreens($0) }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityHint(HostFunction.blackScreens.sentence)
            }
            .home(.blackScreens)
        }
        KitFooter(text: HostFunction.blackScreens.sentence)
    }
}
