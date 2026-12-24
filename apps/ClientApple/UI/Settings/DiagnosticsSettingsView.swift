import CoreProtocol
import SwiftUI

private let diagnosticsPalette = KitPalette.standard

struct DiagnosticsSettingsView: View {
    let store: WorkspaceStore

    private var trace: WalkTraceRecorder {
        store.videoRenderer.walkTrace
    }

    var body: some View {
        let traceSummary = trace.liveSummary
        KitScrollPage {
            KitSection(header: "Client") {
                KitValueRow(title: "Mode", verbatimValue: ClientRuntimeInfo.statusSummary)
                KitValueRow(title: "Protocol", verbatimValue: "v\(ControlMessage.currentProtocolVersion)")
                KitValueRow(title: "Session", value: sessionStatusLabel)
                KitValueRow(title: "Active Route", value: activeRouteLabel)
            }

            inputCheckSection

            KitSection(header: "Video Decoder") {
                KitValueRow(title: "Rendered Frames", verbatimValue: "\(store.videoRenderer.renderedFrameCount)")
                KitValueRow(title: "Keyframe Requests", verbatimValue: "\(store.videoRenderer.keyframeRequestCount)")
                KitValueRow(
                    title: "Dropped Awaiting IDR",
                    verbatimValue: "\(store.videoRenderer.droppedFramesAwaitingKeyframe)"
                )
            }

            KitSection(
                header: "Walk Trace",
                footer: """
                Records frame present and input-to-next-frame times locally. \
                Use a 240 fps camera spot check for end-to-end latency.
                """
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
                KitValueRow(title: "Recorded Frames", verbatimValue: "\(traceSummary.frameCount)")
                if traceSummary.unmeasuredFrameCount > 0 {
                    KitValueRow(title: "Unmeasured Frames", verbatimValue: "\(traceSummary.unmeasuredFrameCount)")
                }
                KitValueRow(title: "Recorded Inputs", verbatimValue: "\(traceSummary.inputCount)")
                KitValueRow(
                    title: "p95 Frame Interval",
                    verbatimValue: formattedMilliseconds(traceSummary.p95FrameIntervalMs)
                )
                KitValueRow(
                    title: "p95 Input to Next Frame",
                    verbatimValue: formattedMilliseconds(traceSummary.p95InputToNextFrameMs)
                )
                ShareLink(
                    item: WalkTraceExportDocument { try trace.exportJSONData() },
                    subject: Text("Vetro Walk Trace"),
                    preview: SharePreview("Vetro Walk Trace")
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
                .disabled(!trace.hasRecordedSamples)
                if trace.hasRecordedSamples {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "trash", tint: .red),
                        title: "Reset Trace",
                        action: { trace.reset() }
                    )
                }
            }
        }
    }

    private var inputCheckSection: some View {
        let forwarder = store.keyboardForwarder
        let counters = forwarder.counters
        return KitSection(header: "Input Check", footer: "Shows if keys, fingers and pictures arrive.") {
            KitValueRow(title: "State", value: forwarder.isForwardingPaused ? "Paused" : "Active")
            KitValueRow(title: "Held Keys", verbatimValue: "\(forwarder.heldScancodes.count)")
            KitValueRow(title: "Keys Pressed", verbatimValue: "\(counters.keysPressedCount)")
            KitValueRow(title: "Keys Released", verbatimValue: "\(counters.keysReleasedCount)")
            KitValueRow(title: "Synthetic Blur Releases", verbatimValue: "\(counters.syntheticReleasesCount)")
            KitValueRow(title: "Pointer Events", verbatimValue: "\(counters.pointerEventsCount)")
            KitValueRow(title: "Scroll Events", verbatimValue: "\(counters.scrollEventsCount)")
            KitValueRow(title: "System Actions", verbatimValue: "\(counters.systemActionsCount)")
            KitValueRow(title: "Last Event", value: counters.lastEventSummary)
        }
    }

    private func formattedMilliseconds(_ value: Double?) -> String {
        guard let value else {
            return "—"
        }
        return String(format: "%.2f ms", value)
    }

    private var sessionStatusLabel: LocalizedStringResource {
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

    private var activeRouteLabel: LocalizedStringResource {
        store.activeTransportRoute?.localizedDisplayName ?? "None"
    }
}
