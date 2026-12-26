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
        case .alerting:
            "This Mac sends an alert to your phone. Open Vetro there to answer."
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
        case .ended(.failed): "This Mac could not finish the request. It did nothing."
        case .notAsked(.noDevice): "No iPhone or iPad controls this Mac now. Open Vetro there and connect first."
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
                KitRow(title: "Test Request", subtitle: controller.approvalTest.line) {
                    Button("Send") {
                        Task { await controller.sendTestApproval() }
                    }
                    .buttonStyle(.kit())
                    .disabled(controller.approvalTest.isWaiting)
                    .accessibilityLabel("Send Test Request")
                }
            }
            .home(.phoneApproval)
            KitFooter(
                text: (route == .notInThisBuild ? "A request" : "Without an alert, a request")
                    + " reaches a device only while Vetro is open there and connected. "
                    + "No answer in 2 minutes means no. View-Only stops each request."
            )
            AskSection(controller: controller)
            AgentHookSection(controller: controller)
        }
    }

    private func alertRow(_ line: String) -> some View {
        let isReady = route == .ready
        return KitRow(
            glyph: KitRowGlyph(systemImage: "bell.badge.fill", tint: isReady ? .red : .gray),
            title: "Alert My Phone When Vetro Is Closed There",
            subtitle: line
        ) {
            if isReady {
                Toggle("Alert My Phone", isOn: Binding(get: { controller.alerts.isOn }, set: controller.turnAlerts))
                    .labelsHidden()
            }
        }
        .home(.phoneAlerts)
    }
}

extension AlertRoute {
    var line: String? {
        switch self {
        case .ready:
            "The alert says only that a Mac needs an answer. You approve with Face ID or Touch ID in Vetro."
        case .notInThisBuild:
            nil
        case .noAccount:
            "This Mac is not signed in to iCloud. Alerts need the same Apple Account on the Mac and the phone."
        }
    }
}
