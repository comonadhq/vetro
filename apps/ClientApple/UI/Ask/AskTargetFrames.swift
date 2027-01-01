import CoreProtocol
import SwiftUI

struct AskTargetFrames: View {
    let store: WorkspaceStore

    @Environment(\.vetroOptics) private var optics
    @State private var isWide = false
    @State private var shown: PictureFrame?

    private struct Wanted: Equatable {
        let frame: PictureFrame?
        let isPictureHeld: Bool
    }

    var body: some View {
        GeometryReader { proxy in
            let targets = store.askTargets
            let frames = targets.map { target in
                store.cursorState.containerRect(
                    of: target.frame.unitRect,
                    in: proxy.size,
                    videoSize: store.videoRenderer.videoSize
                )
            }
            let badges = AskBadge.positions(for: frames, in: proxy.size)
            ZStack(alignment: .topLeading) {
                ForEach(frames.indices, id: \.self) { index in
                    let rect = frames[index]
                    if frames.count == 1 {
                        mark
                            .frame(width: max(rect.width, 18) + 8, height: max(rect.height, 18) + 8)
                            .position(x: rect.midX, y: rect.midY)
                    } else if let badge = badges[index] {
                        numbered(index + 1, rect: rect, badge: badge)
                    }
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
    }

    private var tint: Color {
        if let card = store.approvalCard, card.phase == .asking, card.request.subject.isAskStep {
            return KitButtonFill.consent.color()
        }
        return KitTint.blue.color
    }

    private var mark: some View {
        RoundedRectangle(cornerRadius: KitRadius.small, style: .continuous)
            .strokeBorder(tint, lineWidth: 3)
            .background {
                RoundedRectangle(cornerRadius: KitRadius.small, style: .continuous)
                    .strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
                    .padding(-1.5)
            }
            .padding(isWide && optics.motion == .full ? -4 : 0)
            .task(id: optics.motion == .full ? shown : nil) {
                isWide = false
                guard shown != nil, optics.motion == .full else { return }
                for _ in 0 ..< 2 {
                    for wide in [true, false] {
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeInOut(duration: 0.35)) { isWide = wide }
                        guard await (try? Task.sleep(for: .milliseconds(350))) != nil else { return }
                    }
                }
            }
    }

    @ViewBuilder
    private func numbered(_ number: Int, rect: CGRect, badge: CGRect) -> some View {
        let edge = CGPoint(
            x: min(max(badge.midX, rect.minX), rect.maxX),
            y: min(max(badge.midY, rect.minY), rect.maxY)
        )
        let center = CGPoint(x: badge.midX, y: badge.midY)
        let line = Path { path in
            path.move(to: edge)
            path.addLine(to: center)
        }
        line.stroke(.white, lineWidth: 4)
        line.stroke(tint, lineWidth: 2)
        RoundedRectangle(cornerRadius: KitRadius.small / 2)
            .stroke(tint, lineWidth: 2)
            .frame(width: rect.width + 4, height: rect.height + 3)
            .position(x: rect.midX, y: rect.midY)
        Text(verbatim: "\(number)")
            .font(.system(size: 13, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .frame(width: badge.width, height: badge.height)
            .background(tint, in: .circle)
            .overlay(Circle().stroke(.white, lineWidth: 1.5))
            .position(center)
    }
}

enum AskBadge {
    private static let side: CGFloat = 22

    static func positions(for frames: [CGRect], in size: CGSize) -> [Int: CGRect] {
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
        if let column = column(for: frames, in: bounds) { return column }
        var used: [Int: CGRect] = [:]
        for (index, frame) in frames.enumerated() where frame.intersects(bounds) {
            let area = frame.intersection(bounds)
            let options = candidates(around: area).filter { badge in
                bounds.contains(badge) && !used.values.contains { $0.insetBy(dx: -2, dy: -2).intersects(badge) }
            }
            let clear = options.first { badge in !frames.contains { $0.intersects(badge) } }
            used[index] = clear ?? options.first
        }
        return used
    }

    private static func column(for frames: [CGRect], in bounds: CGRect) -> [Int: CGRect]? {
        guard frames.count > 1, frames.allSatisfy({ $0.intersects(bounds) }) else { return nil }
        let group = frames.reduce(CGRect.null) { $0.union($1) }
        let pitch = side + 3
        let height = CGFloat(frames.count) * pitch - 3
        guard group.height <= height, bounds.height >= height,
              frames.allSatisfy({ abs($0.minX - group.minX) < side }) else { return nil }
        let right = group.maxX + 6
        let x = right + side <= bounds.maxX ? right : group.minX - side - 6
        guard x >= bounds.minX else { return nil }
        let top = min(max(group.midY - height / 2, bounds.minY), bounds.maxY - height)
        let order = frames.indices.sorted { frames[$0].midY < frames[$1].midY }
        var result: [Int: CGRect] = [:]
        for (row, index) in order.enumerated() {
            result[index] = CGRect(x: x, y: top + CGFloat(row) * pitch, width: side, height: side)
        }
        return result
    }

    private static func candidates(around rect: CGRect) -> [CGRect] {
        let x = rect.midX - side / 2
        let y = rect.midY - side / 2
        let left = rect.minX - side - 5
        let right = rect.maxX + 5
        let top = rect.minY - side - 5
        let bottom = rect.maxY + 5
        var points = [(left, y), (right, y)]
        for offset in [side / 2 + 2, -side / 2 - 2, side + 3, -side - 3] {
            points += [(left, y + offset), (right, y + offset)]
        }
        points += [(x, top), (x, bottom)]
        for distance in [side + 3, 2 * (side + 3)] {
            for offset in [-distance, distance] {
                points += [(x + offset, top), (x + offset, bottom)]
            }
        }
        points += [(rect.minX, rect.minY), (rect.maxX - side, rect.minY), (x, y)]
        return points.map { CGRect(x: $0.0, y: $0.1, width: side, height: side) }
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
        let shown = shownPictureRect(videoSize: videoSize, in: containerSize)
        let picture = pictureSize(videoSize: videoSize, in: containerSize)
        return CGRect(
            x: shown.minX + (area.minX - viewportOffset.x) * picture.width,
            y: shown.minY + (area.minY - viewportOffset.y) * picture.height,
            width: area.width * picture.width,
            height: area.height * picture.height
        )
    }

    mutating func showArea(_ area: CGRect, in containerSize: CGSize, videoSize: CGSize) {
        let picture = shownPictureRect(videoSize: videoSize, in: containerSize)
        let shown = containerRect(of: area, in: containerSize, videoSize: videoSize)
        guard picture.height > 0, area.height > 0 else {
            return
        }
        let isSmall = shown.height < Self.smallestShownHeight
        let fitted = Self.fittedVideoRect(videoSize: videoSize, in: containerSize)
        let wanted = min(Self.smallestShownHeight / (area.height * fitted.height), Self.mostHelpfulZoom)
        let scale = isSmall ? max(zoomScale, wanted) : zoomScale
        if isSmall || !picture.contains(shown) {
            setZoomScale(scale, centeredAt: CGPoint(x: area.midX, y: area.midY))
        }
    }
}
