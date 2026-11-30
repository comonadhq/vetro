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
        PredictedCursorRepresentable(isHoldCueActive: isHoldCueActive, isDragging: isDragging)
            .frame(width: 28, height: 28)
            .position(position)
            .allowsHitTesting(false)
    }
}

private struct PredictedCursorRepresentable: UIViewRepresentable {
    let isHoldCueActive: Bool
    let isDragging: Bool

    func makeUIView(context _: Context) -> PredictedCursorIndicatorUIView {
        PredictedCursorIndicatorUIView()
    }

    func updateUIView(_ uiView: PredictedCursorIndicatorUIView, context _: Context) {
        uiView.configure(isHoldCueActive: isHoldCueActive, isDragging: isDragging)
    }
}

@MainActor
final class PredictedCursorIndicatorUIView: UIView {
    private let iconView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        accessibilityIdentifier = "predicted-cursor"
        layer.cornerRadius = 14
        iconView.contentMode = .center
        iconView.tintColor = .white
        iconView.image = UIImage(
            systemName: "cursorarrow",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        iconView.layer.shadowColor = UIColor.black.withAlphaComponent(0.85).cgColor
        iconView.layer.shadowRadius = 2
        iconView.layer.shadowOpacity = 1
        iconView.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(iconView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for PredictedCursorIndicatorUIView")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        iconView.frame = bounds
    }

    func configure(isHoldCueActive: Bool, isDragging: Bool) {
        if isDragging {
            layer.borderWidth = 2.5
            layer.borderColor = tintColor.cgColor
        } else if isHoldCueActive {
            layer.borderWidth = 2.5
            layer.borderColor = UIColor.systemOrange.cgColor
        } else {
            layer.borderWidth = 0
            layer.borderColor = nil
        }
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
