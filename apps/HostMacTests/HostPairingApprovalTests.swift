import Foundation
import SwiftUI
import Testing
@testable import VetroHost

@Suite("Host pairing approvals")
@MainActor
struct HostPairingApprovalTests {
    enum Surface: String, CaseIterable, Sendable {
        case pairDeviceSheet
        case menuBar

        @MainActor
        func text(of host: HostSessionController) throws -> String {
            switch self {
            case .pairDeviceSheet:
                try visibleText(of: PairDeviceSheet(controller: host))
            case .menuBar:
                try visibleText(of: HostMenuBarView(
                    controller: host,
                    version: "v1.0.0 (42)",
                    settingsRoute: .constant(.remoteAccess)
                ))
            }
        }
    }

    @Test("Each pairing surface shows a pending Quick Tunnel approval with Deny", arguments: Surface.allCases)
    func surfaceShowsQuickTunnelApproval(surface: Surface) throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        host.cloudflareState.pendingQuickTunnelApproval = PendingQuickTunnelApprovalPrompt(
            attemptID: UUID(),
            clientName: "Field Tablet",
            shortAuthenticationString: "731905"
        )

        let text = try surface.text(of: host)

        #expect(text.contains("Approve Quick Tunnel pairing for Field Tablet?"))
        #expect(text.contains("Deny"))
    }

    @Test("Each pairing surface shows a pending manual code with Deny", arguments: Surface.allCases)
    func surfaceShowsPendingManualCode(surface: Surface) throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        host.activePairingOffer = try PairDeviceFixture.manualDetails.makeOffer(mode: .manualDetails)

        let text = try surface.text(of: host)

        #expect(text.contains("Match code 482913?"))
        #expect(text.contains("Deny"))
    }

    @Test("The Quick Tunnel approval names its code Session Code, as the rest of the Host does")
    func quickTunnelApprovalNamesTheSessionCode() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        host.cloudflareState.pendingQuickTunnelApproval = PendingQuickTunnelApprovalPrompt(
            attemptID: UUID(),
            clientName: "Field Tablet",
            shortAuthenticationString: "731905"
        )

        let text = try Surface.pairDeviceSheet.text(of: host)

        #expect(text.contains("Session Code: 731905"))
        #expect(!text.contains("SAS"))
    }
}
