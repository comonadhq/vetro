import CoreProtocol
import SwiftUI

private let diagnosticsPalette = KitPalette.standard

struct DiagnosticsSettingsView: View {
    let store: WorkspaceStore

    private var trace: WalkTraceRecorder {
        store.videoRenderer.walkTrace
    }

    var body: some View {
        let traceSummary = trace.summary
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

            KitSection(
                header: "Walk Trace",
                footer: "Records frame present and input-to-next-frame times locally. " +
                    "Use a 240 fps camera spot check for end-to-end latency."
            ) {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "waveform.path.ecg", tint: .blue),
                    title: "Record Walk Trace"
                ) {
                    Toggle(
                        "Record Walk Trace",
                        isOn: Binding(
                            get: { trace.isEnabled },
                            set: { trace.setEnabled($0) }
                        )
                    )
                    .labelsHidden()
                }
                KitValueRow(title: "Recorded Frames", value: "\(traceSummary.frameCount)")
                if traceSummary.unmeasuredFrameCount > 0 {
                    KitValueRow(title: "Unmeasured Frames", value: "\(traceSummary.unmeasuredFrameCount)")
                }
                KitValueRow(title: "Recorded Inputs", value: "\(traceSummary.inputCount)")
                KitValueRow(title: "p95 Frame Interval", value: formattedMilliseconds(traceSummary.p95FrameIntervalMs))
                KitValueRow(
                    title: "p95 Input to Next Frame",
                    value: formattedMilliseconds(traceSummary.p95InputToNextFrameMs)
                )
                ShareLink(
                    item: trace.exportJSONString(),
                    subject: Text("Vetro Walk Trace")
                ) {
                    HStack(spacing: 12) {
                        KitGlyphTile(systemImage: "square.and.arrow.up", tint: .blue, size: 30)
                        Text("Export Walk Trace")
                            .font(.body)
                            .foregroundStyle(diagnosticsPalette.textAction.color)
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                }
                .disabled(
                    traceSummary.frameCount == 0 &&
                        traceSummary.unmeasuredFrameCount == 0 &&
                        trace.inputTimesNs.isEmpty
                )
                if traceSummary.frameCount > 0 ||
                    traceSummary.unmeasuredFrameCount > 0 ||
                    !trace.inputTimesNs.isEmpty {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "trash", tint: .red),
                        title: "Reset Trace",
                        action: { trace.reset() }
                    )
                }
            }
        }
    }

    private func formattedMilliseconds(_ value: Double?) -> String {
        guard let value else {
            return "—"
        }
        return String(format: "%.2f ms", value)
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
