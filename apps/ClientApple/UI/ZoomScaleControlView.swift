import SwiftUI
import UIKit

private let palette = KitPalette.standard

struct ZoomScaleControlView: View {
    let zoomScale: CGFloat
    let viewportCenter: CGPoint
    let isOverPicture: Bool
    let onZoomScaleChange: @MainActor (CGFloat, CGPoint?) -> Void

    private struct Use: Equatable {
        let zoomScale: CGFloat
        let isTouched: Bool
    }

    private static let restDelay: Duration = .seconds(3)

    @Environment(\.vetroOptics) private var optics
    @State private var isResting = false
    @State private var gesturePhase: ZoomScaleGesturePhase = .idle
    @GestureState private var isTouchTracking = false
    @State private var lastFeedbackLabel = ""
    private let selectionFeedback = UISelectionFeedbackGenerator()

    private var label: String {
        ClientZoomPolicy.formatZoomLabel(zoomScale)
    }

    var body: some View {
        Group {
            if ClientZoomPolicy.isZoomed(zoomScale) {
                Text(label)
            } else {
                Image(systemName: "plus.magnifyingglass")
            }
        }
        .font(.subheadline.monospacedDigit().weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .foregroundStyle(gesturePhase.isScrubbing ? Color.white : palette.textBarGlyph.color)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 6)
        .frame(width: FoldGeometryAdapter.zoomPillWidth, height: FoldGeometryAdapter.pillHeight)
        .background {
            if !optics.glass {
                Capsule().fill(fill)
                    .overlay(Capsule().strokeBorder(palette.textBarGlyph.color, lineWidth: 1))
            }
        }
        .glassEffect(optics.glass ? .regular.tint(fill).interactive() : .identity, in: .capsule)
        .pillHighlight()
        .contentShape(.capsule)
        .opacity(isResting && isOverPicture && optics.glass ? 0.45 : 1)
        .task(id: Use(zoomScale: zoomScale, isTouched: gesturePhase.isPressed)) { await rest() }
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
        .accessibilityHint("Tap for 2x or 1x, or drag sideways for fine zoom")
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
        .accessibilityShowsLargeContentViewer {
            Label("Zoom", systemImage: "plus.magnifyingglass")
        }
    }

    private var fill: Color {
        gesturePhase.isScrubbing ? KitTint.blue.solid : palette.barButton.color
    }

    private func rest() async {
        isResting = false
        guard !gesturePhase.isPressed else {
            return
        }
        try? await Task.sleep(for: Self.restDelay)
        guard !Task.isCancelled else {
            return
        }
        withAnimation(KitMotion.settle.animation(in: optics)) {
            isResting = true
        }
    }
}
