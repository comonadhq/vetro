import AVFoundation
import SwiftUI
import UIKit

struct VideoDisplaySurfaceView: View {
    let renderer: HardwareVideoRenderer
    let cursorState: PredictedCursorState
    var showsPointer = true

    var body: some View {
        GeometryReader { geometry in
            let containerSize = geometry.size
            let fittedRect = cursorState.shownPictureRect(videoSize: renderer.videoSize, in: containerSize)
            let zoomScale = cursorState.zoomScale
            let translateX = -cursorState.viewportOffset.x * fittedRect.width * zoomScale
            let translateY = -cursorState.viewportOffset.y * fittedRect.height * zoomScale
            let layerFrame = CGRect(
                x: translateX,
                y: translateY,
                width: fittedRect.width * zoomScale,
                height: fittedRect.height * zoomScale
            )

            ZStack(alignment: .topLeading) {
                Color.black
                if renderer.displayLayer != nil {
                    SampleBufferLayerRepresentable(
                        renderer: renderer,
                        displayLayerRevision: renderer.displayLayerRevision,
                        layerFrame: layerFrame
                    )
                    .frame(width: fittedRect.width, height: fittedRect.height, alignment: .topLeading)
                    .offset(x: fittedRect.origin.x, y: fittedRect.origin.y)
                }
                if !renderer.hasRenderedFrame {
                    VStack(spacing: 8) {
                        Image(systemName: "display")
                            .font(.system(size: 28, weight: .regular))
                        Text("Waiting for the Mac screen")
                            .font(.footnote.weight(.medium))
                    }
                    .foregroundStyle(.white.opacity(0.72))
                    .accessibilityElement(children: .combine)
                    .frame(width: containerSize.width, height: containerSize.height)
                }
                if showsPointer, cursorState.isCursorVisibleInViewport {
                    PredictedCursorOverlayView(
                        position: cursorState.cursorPoint(in: containerSize, videoSize: renderer.videoSize),
                        isHoldCueActive: cursorState.isHoldCueActive,
                        isDragging: cursorState.isDragging,
                        isLocked: cursorState.dragLock != .none
                    )
                }
            }
            .clipped()
            .accessibilityHidden(true)
        }
    }
}

struct PredictedCursorOverlayView: View {
    let position: CGPoint
    let isHoldCueActive: Bool
    let isDragging: Bool
    var isLocked = false

    var body: some View {
        PredictedCursorRepresentable(isHoldCueActive: isHoldCueActive, isDragging: isDragging, isLocked: isLocked)
            .frame(width: 28, height: 28)
            .position(position)
            .allowsHitTesting(false)
    }
}

private struct PredictedCursorRepresentable: UIViewRepresentable {
    let isHoldCueActive: Bool
    let isDragging: Bool
    let isLocked: Bool

    func makeUIView(context _: Context) -> PredictedCursorIndicatorUIView {
        PredictedCursorIndicatorUIView()
    }

    func updateUIView(_ uiView: PredictedCursorIndicatorUIView, context _: Context) {
        uiView.configure(isHoldCueActive: isHoldCueActive, isDragging: isDragging, isLocked: isLocked)
    }
}

@MainActor
final class PredictedCursorIndicatorUIView: UIView {
    private static let middleFromTip = CGVector(dx: 4.5, dy: 7.75)
    private let iconView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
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
        iconView.frame = bounds.offsetBy(dx: Self.middleFromTip.dx, dy: Self.middleFromTip.dy)
    }

    func configure(isHoldCueActive: Bool, isDragging: Bool, isLocked: Bool = false) {
        backgroundColor = isLocked ? tintColor.withAlphaComponent(0.55) : .clear
        if isDragging || isLocked {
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
    let renderer: HardwareVideoRenderer
    let displayLayerRevision: UInt64
    let layerFrame: CGRect

    func makeUIView(context _: Context) -> DisplayLayerContainerView {
        let view = DisplayLayerContainerView()
        if let displayLayer = renderer.displayLayer {
            view.attach(displayLayer: displayLayer, layerFrame: layerFrame)
        }
        return view
    }

    func updateUIView(_ uiView: DisplayLayerContainerView, context _: Context) {
        if let displayLayer = renderer.displayLayer {
            uiView.attach(displayLayer: displayLayer, layerFrame: layerFrame)
        }
    }
}

@MainActor
private final class DisplayLayerContainerView: UIView {
    private weak var attachedLayer: AVSampleBufferDisplayLayer?
    private var targetLayerFrame: CGRect = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for DisplayLayerContainerView")
    }

    func attach(displayLayer: AVSampleBufferDisplayLayer, layerFrame: CGRect) {
        targetLayerFrame = layerFrame
        if attachedLayer !== displayLayer {
            attachedLayer?.removeFromSuperlayer()
            for sublayer in layer.sublayers ?? []
                where sublayer is AVSampleBufferDisplayLayer && sublayer !== displayLayer {
                sublayer.removeFromSuperlayer()
            }
            if displayLayer.superlayer !== layer {
                layer.addSublayer(displayLayer)
            }
            attachedLayer = displayLayer
        }
        applyLayerFrame()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyLayerFrame()
    }

    private func applyLayerFrame() {
        let activeLayer = attachedLayer ?? layer.sublayers?.compactMap { $0 as? AVSampleBufferDisplayLayer }.last
        guard let activeLayer else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        activeLayer.frame = targetLayerFrame
        CATransaction.commit()
    }
}
