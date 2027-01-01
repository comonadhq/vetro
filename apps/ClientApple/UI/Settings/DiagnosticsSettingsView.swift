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
            KitSection(header: "This Device") {
                KitValueRow(title: "Mode", verbatimValue: ClientRuntimeInfo.statusSummary)
                KitValueRow(title: "Connection Version", verbatimValue: "v\(ControlMessage.currentProtocolVersion)")
                KitValueRow(title: "Session", value: sessionStatusLabel)
                if let tries = store.failoverStatus.tries {
                    KitValueRow(title: "Reconnecting…", value: "Attempt \(tries.cycle) of \(tries.maxCycles)")
                }
                KitValueRow(title: "Active Route", value: activeRouteLabel)
            }

            if let detail = store.supportDetail {
                KitSection(
                    header: "Last Technical Error",
                    footer: "Only this page shows it. It goes away after a good connection."
                ) {
                    Text(verbatim: detail.text)
                        .font(.footnote.monospaced())
                        .foregroundStyle(diagnosticsPalette.textSecondary.color)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, KitMetrics.rowInset)
                        .padding(.vertical, 12)
                }
                .accessibilityIdentifier("diagnostics.supportDetail")
            }

            inputCheckSection

            KitSection(header: "Mac Picture") {
                KitValueRow(title: "Pictures Shown", verbatimValue: "\(store.videoRenderer.renderedFrameCount)")
                KitValueRow(
                    title: "Requests for a Full Picture",
                    verbatimValue: "\(store.videoRenderer.keyframeRequestCount)"
                )
                KitValueRow(
                    title: "Pictures Left Out",
                    verbatimValue: "\(store.videoRenderer.droppedFramesAwaitingKeyframe)"
                )
            }

            KitSection(
                header: "Timing",
                footer: "The times stay on this device until you export them."
            ) {
                FunctionSwitch(
                    .recordTiming,
                    isOn: Binding(get: { trace.isEnabled }, set: { trace.setEnabled($0) })
                )
                KitValueRow(title: "Recorded Pictures", verbatimValue: "\(traceSummary.frameCount)")
                if traceSummary.unmeasuredFrameCount > 0 {
                    KitValueRow(title: "Pictures with No Time", verbatimValue: "\(traceSummary.unmeasuredFrameCount)")
                }
                KitValueRow(title: "Recorded Inputs", verbatimValue: "\(traceSummary.inputCount)")
                KitValueRow(
                    title: "Picture Interval (95%)",
                    verbatimValue: Self.milliseconds(traceSummary.p95FrameIntervalMs)
                )
                KitValueRow(
                    title: "Input to Next Picture (95%)",
                    verbatimValue: Self.milliseconds(traceSummary.p95InputToNextFrameMs)
                )
                ShareLink(
                    item: WalkTraceExportDocument { try trace.exportJSONData() },
                    subject: Text("Vetro Timing"),
                    preview: SharePreview("Vetro Timing")
                ) {
                    HStack(spacing: 12) {
                        KitGlyphTile(systemImage: "square.and.arrow.up", tint: .blue, size: 30)
                        Text("Export Timing")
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
                        title: "Reset Timing",
                        action: { trace.reset() }
                    )
                }
            }
        }
    }

    private var inputCheckSection: some View {
        let forwarder = store.keyboardForwarder
        let counters = forwarder.counters
        return KitSection(header: VetroFunction.inputCheck.title, footer: VetroFunction.inputCheck.sentence) {
            KitValueRow(title: "State", value: forwarder.isForwardingPaused ? "Paused" : "Active")
            KitValueRow(title: "Held Keys", verbatimValue: "\(forwarder.heldScancodes.count)")
            KitValueRow(title: "Keys Pressed", verbatimValue: "\(counters.keysPressedCount)")
            KitValueRow(title: "Keys Released", verbatimValue: "\(counters.keysReleasedCount)")
            KitValueRow(title: "Keys Released by Vetro", verbatimValue: "\(counters.syntheticReleasesCount)")
            KitValueRow(title: "Pointer Events", verbatimValue: "\(counters.pointerEventsCount)")
            KitValueRow(title: "Scroll Events", verbatimValue: "\(counters.scrollEventsCount)")
            KitValueRow(title: "System Actions", verbatimValue: "\(counters.systemActionsCount)")
            KitValueRow(title: "Last Event", value: counters.lastEventSummary)
        }
        .home(.inputCheck)
    }

    static func milliseconds(_ value: Double?, locale: Locale = .current) -> String {
        guard let value else {
            return "—"
        }
        let digits = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2)).grouping(.never)
        return Measurement(value: value, unit: UnitDuration.milliseconds).formatted(
            .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: digits).locale(locale)
        )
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
