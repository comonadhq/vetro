import SwiftUI
import UIKit

private let palette = KitPalette.standard

struct ZoomScaleControlView: View {
    let zoomScale: CGFloat
    let viewportCenter: CGPoint
    let minHeight: CGFloat
    let onZoomScaleChange: @MainActor (CGFloat, CGPoint?) -> Void

    @State private var gesturePhase: ZoomScaleGesturePhase = .idle
    @GestureState private var isTouchTracking = false
    @State private var lastFeedbackLabel = ""
    private let selectionFeedback = UISelectionFeedbackGenerator()

    private var label: String {
        ClientZoomPolicy.formatZoomLabel(zoomScale)
    }

    var body: some View {
        VStack(spacing: 7) {
            Text(label)
                .font(.title3.monospacedDigit().weight(.semibold))
            Text("Zoom")
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(gesturePhase.isScrubbing ? Color.white : palette.textPrimary.color)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity)
        .background(
            gesturePhase.isScrubbing
                ? KitTint.blue.color
                : KitTint.blue.color.opacity(gesturePhase.isPressed ? 0.18 : 0),
            in: .rect(cornerRadius: KitRadius.tile, style: .continuous)
        )
        .background(palette.card.color, in: .rect(cornerRadius: KitRadius.tile, style: .continuous))
        .contentShape(.rect)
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
                    if let update = gesturePhase.update(
                        currentScale: zoomScale,
                        viewportCenter: viewportCenter,
                        translation: value.translation
                    ) {
                        let nextLabel = ClientZoomPolicy.formatZoomLabel(update.scale)
                        if nextLabel != lastFeedbackLabel {
                            selectionFeedback.selectionChanged()
                            lastFeedbackLabel = nextLabel
                        }
                        onZoomScaleChange(update.scale, update.anchorCenter)
                    }
                }
                .onEnded { value in
                    var activeScale = zoomScale
                    if let finalUpdate = gesturePhase.update(
                        currentScale: activeScale,
                        viewportCenter: viewportCenter,
                        translation: value.translation
                    ) {
                        activeScale = finalUpdate.scale
                        onZoomScaleChange(finalUpdate.scale, finalUpdate.anchorCenter)
                    }
                    if let tappedScale = gesturePhase.finish(currentScale: activeScale) {
                        onZoomScaleChange(tappedScale, nil)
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
            onZoomScaleChange(ClientZoomPolicy.nextTapZoomScale(from: zoomScale), nil)
        }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                let next = PredictedCursorState.clampedZoomScale(((zoomScale * 10).rounded() + 1) / 10)
                onZoomScaleChange(next, nil)
            case .decrement:
                let next = PredictedCursorState.clampedZoomScale(((zoomScale * 10).rounded() - 1) / 10)
                onZoomScaleChange(next, nil)
            @unknown default:
                break
            }
        }
    }
}
