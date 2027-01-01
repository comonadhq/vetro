import CoreProtocol
import NetworkAdapters
import SwiftUI

extension HostApprovalTest {
    var line: String {
        switch self {
        case .notSent:
            "Shows on your iPhone or iPad what a request looks like. Nothing changes on this Mac."
        case let .waiting(deviceName):
            "Waiting for the answer on \(deviceName)."
        case .sendingAlert:
            "This Mac sends an alert to your phone…"
        case .alerting:
            "This Mac sent an alert to your phone. Open Vetro there to answer."
        case let .finished(outcome):
            outcome.line
        }
    }
}

private extension ApprovalOutcome {
    var line: String {
        switch self {
        case .ended(.done): "Approved. Your phone can answer this Mac."
        case .ended(.denied): "Denied on the phone. This Mac did nothing."
        case .ended(.expired): "Nobody answered in time. This Mac did nothing."
        case .ended(.withdrawn): "The connection or the control of this Mac ended. This Mac did nothing."
        case .ended(.changed): "The request changed before the answer. This Mac did nothing."
        case .ended(.failed): "This Mac couldn’t finish the request. It did nothing."
        case .notAsked(.noDevice): "No iPhone or iPad controls this Mac now. Open Vetro there and connect first."
        case .notAsked(.alertNotSent): "This Mac couldn’t send the alert. Check its connection, then try again."
        case .notAsked(.nobodyConnected):
            "No phone connected in 1 minute. If no alert came, check Alerts From Your Macs there. "
                + "If one came, check the connection of the phone."
        case .notAsked(.olderDevice): "Update Vetro on your iPhone or iPad first."
        case .notAsked(.viewOnly): "View-Only is on, or somebody stopped sharing. No device can approve now."
        case .notAsked(.refused(.busy)): "Another request waits for its answer."
        case .notAsked(.refused(.tooMany)): "Too many requests. Wait a minute."
        case .notAsked(.tooManyAlerts): "Too many alerts. Wait 10 minutes, or open Vetro on your phone."
        }
    }
}

struct ApprovalsPane: View {
    let controller: HostSessionController

    private var route: AlertRoute {
        controller.alerts.services.sender.route
    }

    private static let otherSwitch =
        "Also turn on Alerts From Your Macs in Vetro on your phone, in Settings. Both need the same Apple Account."

    var body: some View {
        KitPage {
            KitSectionHeader(title: "Ask on Your Phone")
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark.shield.fill", tint: .green),
                    title: "Approve With Face ID or Touch ID",
                    subtitle: "This Mac asks for one exact thing. "
                        + "Your iPhone or iPad shows it, and only your answer there lets it happen."
                )
                if let line = route.line {
                    alertRow(line)
                }
                KitRow(title: "Test Request", subtitle: testLine) {
                    Button("Send") {
                        Task { await controller.sendTestApproval() }
                    }
                    .buttonStyle(.kit())
                    .disabled(controller.approvalTest.isWaiting)
                    .accessibilityLabel("Send Test Request")
                }
            }
            .home(.phoneApproval)
            KitFooter(text: footer)
            RemoteUnlockSection(controller: controller)
            AgentHookSection(controller: controller)
        }
    }

    private var testLine: String {
        guard controller.approvalTest == .finished(.notAsked(.noDevice)), route == .ready,
              !controller.alerts.isOn else {
            return controller.approvalTest.line
        }
        return "No phone is connected. Open Vetro there, or turn on Alert My Phone above."
    }

    private var footer: String {
        (route == .ready
            ? "With alerts off, a request arrives only while Vetro is open and connected on your phone. "
            + "If no phone connects in 1 minute, nothing is approved. "
            : "A request arrives only while Vetro is open and connected on your phone. ")
            + "View-Only stops each request."
    }

    private func alertRow(_ line: String) -> some View {
        let isReady = route == .ready
        return KitRow(
            glyph: KitRowGlyph(systemImage: "bell.badge.fill", tint: isReady ? .blue : .gray),
            title: "Alert My Phone",
            subtitle: isReady && controller.alerts.isOn ? Self.otherSwitch : line
        ) {
            if isReady {
                Toggle("Alert My Phone", isOn: Binding(get: { controller.alerts.isOn }, set: controller.turnAlerts))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
        .home(.phoneAlerts)
    }
}

extension AlertRoute {
    var line: String? {
        switch self {
        case .ready:
            "Tells your phone that this Mac needs an answer, also when Vetro is closed there."
        case .notInThisBuild:
            nil
        case .noAccount:
            "This Mac isn’t signed in to iCloud. Alerts need the same Apple Account on the Mac and the phone."
        }
    }
}
