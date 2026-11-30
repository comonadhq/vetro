import AVFoundation
import SwiftUI
import UIKit

struct VideoDisplaySurfaceView: View {
    let renderer: HardwareVideoRenderer
    let cursorState: PredictedCursorState

    var body: some View {
        GeometryReader { geometry in
            let containerSize = geometry.size
            let fittedRect = PredictedCursorState.fittedVideoRect(videoSize: renderer.videoSize, in: containerSize)
            let zoomScale = cursorState.zoomScale
            let translateX = -cursorState.viewportOffset.x * fittedRect.width * zoomScale
            let translateY = -cursorState.viewportOffset.y * fittedRect.height * zoomScale

            ZStack(alignment: .topLeading) {
                Color.black
                if let displayLayer = renderer.displayLayer {
                    ZStack(alignment: .topLeading) {
                        SampleBufferLayerRepresentable(displayLayer: displayLayer)
                            .frame(width: fittedRect.width * zoomScale, height: fittedRect.height * zoomScale)
                            .offset(x: translateX, y: translateY)
                    }
                    .frame(width: fittedRect.width, height: fittedRect.height, alignment: .topLeading)
                    .clipped()
                    .offset(x: fittedRect.origin.x, y: fittedRect.origin.y)
                }
                if renderer.renderedFrameCount == 0 {
                    ContentUnavailableView(
                        "Waiting for Mac Display",
                        systemImage: "display",
                        description: Text("Waiting for the first keyframe from your Mac.")
                    )
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: containerSize.width, height: containerSize.height)
                }
                PredictedCursorOverlayView(
                    position: cursorState.cursorPoint(in: containerSize, videoSize: renderer.videoSize),
                    isHoldCueActive: cursorState.isHoldCueActive,
                    isDragging: cursorState.isDragging
                )
            }
            .clipped()
        }
    }
}

struct PredictedCursorOverlayView: View {
    let position: CGPoint
    let isHoldCueActive: Bool
    let isDragging: Bool

    var body: some View {
        ZStack {
            if isHoldCueActive || isDragging {
                Circle()
                    .stroke(isDragging ? Color.accentColor : Color.orange, lineWidth: 2.5)
                    .frame(width: 28, height: 28)
            }
            Image(systemName: "cursorarrow")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.85), radius: 2, x: 0, y: 1)
        }
        .position(position)
        .allowsHitTesting(false)
        .accessibilityIdentifier("predicted-cursor")
    }
}

private struct SampleBufferLayerRepresentable: UIViewRepresentable {
    let displayLayer: AVSampleBufferDisplayLayer

    func makeUIView(context _: Context) -> DisplayLayerContainerView {
        let view = DisplayLayerContainerView()
        view.attach(displayLayer: displayLayer)
        return view
    }

    func updateUIView(_ uiView: DisplayLayerContainerView, context _: Context) {
        uiView.attach(displayLayer: displayLayer)
    }
}

@MainActor
private final class DisplayLayerContainerView: UIView {
    private var attachedLayer: AVSampleBufferDisplayLayer?

    func attach(displayLayer: AVSampleBufferDisplayLayer) {
        guard attachedLayer !== displayLayer else {
            displayLayer.frame = bounds
            return
        }
        attachedLayer?.removeFromSuperlayer()
        displayLayer.frame = bounds
        layer.addSublayer(displayLayer)
        attachedLayer = displayLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        attachedLayer?.frame = bounds
    }
}
