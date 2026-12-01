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
