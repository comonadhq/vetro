import CoreProtocol
import SwiftUI

struct AskTargetFrames: View {
    let store: WorkspaceStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isWide = false
    @State private var shown: PictureFrame?

    private struct Wanted: Equatable {
        let frame: PictureFrame?
        let isPictureHeld: Bool
    }

    var body: some View {
        GeometryReader { proxy in
            let targets = store.askTargets
            ZStack(alignment: .topLeading) {
                ForEach(targets.indices, id: \.self) { index in
                    let rect = store.cursorState.containerRect(
                        of: targets[index].frame.unitRect,
                        in: proxy.size,
                        videoSize: store.videoRenderer.videoSize
                    )
                    mark(number: targets.count > 1 ? index + 1 : nil)
                        .frame(width: max(rect.width, 18) + 8, height: max(rect.height, 18) + 8)
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            .onChange(
                of: Wanted(
                    frame: targets.count == 1 ? targets.first?.frame : nil,
                    isPictureHeld: store.isPictureHeld
                ),
                initial: true
            ) { _, wanted in
                guard !wanted.isPictureHeld, shown != wanted.frame else {
                    return
                }
                shown = wanted.frame
                if let frame = wanted.frame {
                    store.cursorState.showArea(
                        frame.unitRect,
                        in: proxy.size,
                        videoSize: store.videoRenderer.videoSize
                    )
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else {
                return
            }
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                isWide = true
            }
        }
    }

    private func mark(number: Int?) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(KitTint.orange.color, lineWidth: 3)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
                    .padding(-1.5)
            }
            .overlay(alignment: .topLeading) {
                if let number {
                    Text(verbatim: "\(number)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(KitTint.orange.color, in: .circle)
                        .offset(x: -10, y: -10)
                }
            }
            .padding(isWide ? -4 : 0)
    }
}

extension PictureFrame {
    var unitRect: CGRect {
        let whole = CGFloat(Self.whole)
        return CGRect(
            x: CGFloat(x) / whole,
            y: CGFloat(y) / whole,
            width: CGFloat(width) / whole,
            height: CGFloat(height) / whole
        )
    }
}

extension PredictedCursorState {
    private static let smallestShownHeight: CGFloat = 16
    private static let mostHelpfulZoom: CGFloat = 2.5

    func containerRect(of area: CGRect, in containerSize: CGSize, videoSize: CGSize) -> CGRect {
        let picture = shownPictureRect(videoSize: videoSize, in: containerSize)
        return CGRect(
            x: picture.minX + (area.minX - viewportOffset.x) * zoomScale * picture.width,
            y: picture.minY + (area.minY - viewportOffset.y) * zoomScale * picture.height,
            width: area.width * zoomScale * picture.width,
            height: area.height * zoomScale * picture.height
        )
    }

    mutating func showArea(_ area: CGRect, in containerSize: CGSize, videoSize: CGSize) {
        let picture = shownPictureRect(videoSize: videoSize, in: containerSize)
        let shown = containerRect(of: area, in: containerSize, videoSize: videoSize)
        guard picture.height > 0, area.height > 0 else {
            return
        }
        let isSmall = shown.height < Self.smallestShownHeight
        let wanted = min(Self.smallestShownHeight / (area.height * picture.height), Self.mostHelpfulZoom)
        let scale = isSmall ? max(zoomScale, wanted) : zoomScale
        if isSmall || !picture.contains(shown) {
            setZoomScale(scale, centeredAt: CGPoint(x: area.midX, y: area.midY))
        }
    }
}
