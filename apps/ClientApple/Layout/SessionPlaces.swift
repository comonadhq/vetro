import CoreGraphics
import SwiftUI

enum SessionSurface: String, CaseIterable, Sendable {
    case picture
    case trackpad
    case keys
    case shortcutBar
    case splitDivider
}

enum SessionOverlay: String, CaseIterable, Sendable {
    case guideCard
    case message
    case speedCard
    case composition
    case keyboardSwap
    case toolButton
    case openTools
}

struct SessionPlaces: Equatable, Sendable {
    let layout: WorkspaceLayoutRects
    let snapshot: FoldGeometrySnapshot
    var canSwapKeyboard = false
    var isSpeedCardOpen = false
    var hasSpeedSentence = false

    private var toolCenter: CGPoint {
        FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
    }

    private var hasSwapButton: Bool {
        canSwapKeyboard && layout.keyboard != nil && !isSpeedCardOpen
    }

    var buttons: CGRect {
        FoldGeometryAdapter.buttonsFrame(in: layout, snapshot: snapshot, hasSwapButton: hasSwapButton)
    }

    func frame(of surface: SessionSurface) -> CGRect? {
        switch surface {
        case .picture: layout.videoFrame
        case .trackpad: layout.trackpadFrame
        case .keys: layout.keyboard?.frame
        case .shortcutBar: layout.shortcutBarFrame
        case .splitDivider: layout.dividerFrame
        }
    }

    func frame(of overlay: SessionOverlay) -> CGRect? {
        switch overlay {
        case .guideCard: guideCard
        case .message:
            FoldGeometryAdapter.bannerArea(in: layout, snapshot: snapshot, hasSwapButton: hasSwapButton)
        case .speedCard: speedCard
        case .composition: composition
        case .keyboardSwap: keyboardSwap
        case .toolButton: .square(at: toolCenter, side: FoldGeometryAdapter.toolButtonSize)
        case .openTools: toolFan ?? toolList
        }
    }

    private var guideCard: CGRect? {
        layout.trackpadFrame.map { trackpad in
            let insets = FoldGeometryAdapter.guideCardInsets(
                in: layout,
                snapshot: snapshot,
                hasSwapButton: hasSwapButton
            )
            return CGRect(
                x: trackpad.minX + insets.leading,
                y: trackpad.minY,
                width: trackpad.width - insets.leading - insets.trailing,
                height: trackpad.height
            )
        }
    }

    private var keyboardSwap: CGRect? {
        guard hasSwapButton else {
            return nil
        }
        let center = FoldGeometryAdapter.swapButtonCenter(from: toolCenter, in: layout, snapshot: snapshot)
        return .square(at: center, side: FoldGeometryAdapter.swapButtonSize)
    }

    var toolList: CGRect {
        FoldGeometryAdapter.toolListFrame(for: toolCenter, snapshot: snapshot)
    }

    var toolFan: CGRect? {
        FoldGeometryAdapter.fanFits(above: toolCenter, snapshot: snapshot)
            ? ToolFanGeometry.frame(around: toolCenter, isLeftHanded: snapshot.isLeftHanded)
            : nil
    }

    private var speedCard: CGRect? {
        guard isSpeedCardOpen else {
            return nil
        }
        return SpeedCardPlace.frame(
            in: layout,
            snapshot: snapshot,
            buttonCenter: toolCenter,
            hasSentence: hasSpeedSentence
        )
    }

    private var composition: CGRect? {
        guard var bubble = CompositionPlace.frame(in: layout) else {
            return nil
        }
        if let crease = FoldGeometryAdapter.keptCrease(in: snapshot), crease.frame.intersects(bubble) {
            switch crease.orientation {
            case .vertical: bubble = bubble.cut(from: bubble.minX, to: crease.frame.minX)
            case .horizontal: bubble = bubble.offsetBy(dx: 0, dy: crease.frame.minY - bubble.maxY)
            }
        }
        guard bubble.intersects(buttons) else {
            return bubble
        }
        return snapshot.isLeftHanded
            ? bubble.cut(from: buttons.maxX + CompositionPlace.edge, to: bubble.maxX)
            : bubble.cut(from: bubble.minX, to: buttons.minX - CompositionPlace.edge)
    }
}

private extension CGRect {
    func cut(from left: CGFloat, to right: CGFloat) -> CGRect {
        CGRect(x: left, y: minY, width: max(0, right - left), height: height)
    }
}

extension View {
    func placed(_ surface: SessionSurface, in places: SessionPlaces) -> some View {
        placed(in: places.frame(of: surface), alignment: .center)
    }

    func placed(
        _ overlay: SessionOverlay,
        in places: SessionPlaces,
        alignment: Alignment = .center
    ) -> some View {
        placed(in: places.frame(of: overlay), alignment: alignment)
    }
}

private extension View {
    func placed(in frame: CGRect?, alignment: Alignment) -> some View {
        let frame = frame ?? .zero
        return self.frame(width: frame.width, height: frame.height, alignment: alignment)
            .offset(x: frame.minX, y: frame.minY)
    }
}
