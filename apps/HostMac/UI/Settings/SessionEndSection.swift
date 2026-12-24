import SwiftUI

struct SessionEndSection: View {
    let controller: HostSessionController

    var body: some View {
        KitSectionHeader(title: "Sessions")
        KitCard {
            KitRow(title: HostFunction.sessionEnd.title, subtitle: controller.sharing.sessionEndAction.explanation) {
                Picker(
                    HostFunction.sessionEnd.title,
                    selection: Binding(
                        get: { controller.sharing.sessionEndAction },
                        set: { controller.setSessionEndAction($0) }
                    )
                ) {
                    ForEach(SessionEndAction.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            .home(.sessionEnd)
        }
        if controller.sharing.sessionEndAction != .nothing {
            KitFooter(text: "Vetro does nothing when a new Session starts or when a person uses the Mac.")
        }
    }
}

extension SessionEndAction {
    var title: String {
        switch self {
        case .nothing: "Do Nothing"
        case .lock: "Lock the Mac"
        case .sleep: "Sleep the Mac"
        }
    }

    var explanation: String {
        switch self {
        case .nothing: "The Mac stays as it is."
        case .lock: "The Mac locks after 60 seconds."
        case .sleep: "The Mac locks after 60 seconds and then sleeps."
        }
    }
}
