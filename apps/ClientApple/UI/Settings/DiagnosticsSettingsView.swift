import CoreProtocol
import SwiftUI

struct DiagnosticsSettingsView: View {
    let store: WorkspaceStore

    var body: some View {
        KitScrollPage {
            KitSection(header: "Client") {
                KitValueRow(title: "Mode", value: ClientRuntimeInfo.statusSummary)
                KitValueRow(title: "Protocol", value: "v\(ControlMessage.currentProtocolVersion)")
                KitValueRow(title: "Session", value: sessionStatusLabel)
                KitValueRow(title: "Active Route", value: activeRouteLabel)
            }

            KitSection(header: "Video Decoder") {
                KitValueRow(title: "Rendered Frames", value: "\(store.videoRenderer.renderedFrameCount)")
                KitValueRow(title: "Keyframe Requests", value: "\(store.videoRenderer.keyframeRequestCount)")
                KitValueRow(
                    title: "Dropped Awaiting IDR",
                    value: "\(store.videoRenderer.droppedFramesAwaitingKeyframe)"
                )
            }
        }
    }

    private var sessionStatusLabel: String {
        switch store.connectionState {
        case .disconnected:
            "Idle"
        case .pairing:
            "Pairing"
        case let .connecting(hostName):
            "Connecting (\(hostName))"
        case let .reconnecting(hostName):
            "Reconnecting (\(hostName))"
        case let .connected(hostName, _, _):
            "Connected (\(hostName))"
        case .failed:
            "Failed"
        }
    }

    private var activeRouteLabel: String {
        guard let route = store.activeTransportRoute else {
            return "None"
        }
        switch route {
        case .localNetwork:
            return "Local Network"
        case .tailnet:
            return "Tailscale"
        case .cloudflareNamedTunnel:
            return "Cloudflare Tunnel"
        case .cloudflareQuickTunnel:
            return "Quick Tunnel"
        }
    }
}
