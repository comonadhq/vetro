import SwiftUI
import UIKit

struct ZoomScaleControlView: View {
    let zoomScale: CGFloat
    let isCompact: Bool
    let onZoomScaleChange: @MainActor (CGFloat) -> Void

    @State private var gesturePhase: ZoomScaleGesturePhase = .idle
    @GestureState private var isTouchTracking = false
    @State private var lastFeedbackLabel = ""
    private let selectionFeedback = UISelectionFeedbackGenerator()

    private var label: String {
        ClientZoomPolicy.formatZoomLabel(zoomScale)
    }

    var body: some View {
        Text(label)
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(gesturePhase.isScrubbing ? Color.white : Color.accentColor)
            .padding(.horizontal, isCompact ? 8 : 10)
            .padding(.vertical, isCompact ? 4 : 6)
            .frame(minWidth: isCompact ? 38 : 44)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        gesturePhase.isScrubbing
                            ? Color.accentColor
                            : Color.accentColor.opacity(gesturePhase.isPressed ? 0.24 : 0.14)
                    )
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($isTouchTracking) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        if !gesturePhase.isPressed {
                            selectionFeedback.prepare()
                            lastFeedbackLabel = label
                        }
                        if let nextScale = gesturePhase.update(
                            currentScale: zoomScale,
                            translation: value.translation
                        ) {
                            let nextLabel = ClientZoomPolicy.formatZoomLabel(nextScale)
                            if nextLabel != lastFeedbackLabel {
                                selectionFeedback.selectionChanged()
                                lastFeedbackLabel = nextLabel
                            }
                            onZoomScaleChange(nextScale)
                        }
                    }
                    .onEnded { value in
                        var activeScale = zoomScale
                        if let finalScrubScale = gesturePhase.update(
                            currentScale: activeScale,
                            translation: value.translation
                        ) {
                            activeScale = finalScrubScale
                            onZoomScaleChange(finalScrubScale)
                        }
                        if let tappedScale = gesturePhase.finish(currentScale: activeScale) {
                            onZoomScaleChange(tappedScale)
                        }
                    }
            )
            .onChange(of: isTouchTracking) { _, active in
                if !active, gesturePhase != .idle {
                    gesturePhase.cancel()
                }
            }
            .overlay(alignment: .top) {
                if gesturePhase.isScrubbing {
                    ZoomScrubHUDView(zoomScale: zoomScale, isCompact: isCompact)
                        .fixedSize()
                        .offset(y: isCompact ? 34 : 40)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("workspace.zoomButton")
            .accessibilityLabel("Zoom")
            .accessibilityValue(label)
            .accessibilityHint("Tap to cycle 1x, 2x, 4x, 8x, or drag sideways for fine zoom")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                onZoomScaleChange(ClientZoomPolicy.nextTapZoomScale(from: zoomScale))
            }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    onZoomScaleChange(PredictedCursorState.clampedZoomScale(((zoomScale * 10).rounded() + 1) / 10))
                case .decrement:
                    onZoomScaleChange(PredictedCursorState.clampedZoomScale(((zoomScale * 10).rounded() - 1) / 10))
                @unknown default:
                    break
                }
            }
    }
}

private struct ZoomScrubHUDView: View {
    let zoomScale: CGFloat
    let isCompact: Bool

    private var trackWidth: CGFloat {
        isCompact ? 116 : 140
    }

    var body: some View {
        let progress = ClientZoomPolicy.normalizedProgress(for: zoomScale)
        VStack(spacing: 4) {
            Text(ClientZoomPolicy.formatZoomLabel(zoomScale))
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(.primary)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.18))
                    .frame(width: trackWidth, height: 4)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(4, trackWidth * progress), height: 4)
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 10, height: 10)
                    .offset(x: (trackWidth - 10) * progress)
            }
            HStack {
                ForEach(ClientZoomPolicy.tapStops, id: \.self) { stop in
                    Text(ClientZoomPolicy.formatZoomLabel(stop))
                        .font(.system(size: 9, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if stop != ClientZoomPolicy.tapStops.last {
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(width: trackWidth)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 6, y: 2)
    }
}
