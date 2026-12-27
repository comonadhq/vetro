import CoreGraphics
import SwiftUI

enum SessionSurface: String, CaseIterable, Sendable {
    case picture
    case trackpad
    case keys
    case shortcutBar
    case splitDivider
    case answerPanel
}

enum SessionOverlay: String, CaseIterable, Sendable {
    case guideCard
    case message
    case speedCard
    case composition
    case firstHandle
    case secondHandle
    case keyboardSwap
    case toolButton
    case openTools
    case gamepad
    case microphoneBadge
}

struct SessionPlaces: Equatable, Sendable {
    let layout: WorkspaceLayoutRects
    let snapshot: FoldGeometrySnapshot
    var panel: ApprovalPlacement?
    var panelKeepsMessages = false
    var canSwapKeyboard = false
    var pulledKeys: KeyboardPlacement?
    var isSpeedCardOpen = false
    var isComposing = false
    var hasSpeedSentence = false
    var gamepadMoves: GamepadLayout.Moves = [:]

    private var toolCenter: CGPoint {
        FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
    }

    private var hasSwapButton: Bool {
        canSwapKeyboard && layout.keyboard != nil && !isSpeedCardOpen && panel == nil
    }

    var keys: KeyboardPlacement? {
        layout.keyboard ?? pulledKeys
    }

    private var handles: [CGRect] {
        let handles = FoldGeometryAdapter.handleFrames(in: layout, snapshot: snapshot)
        return isSpeedCardOpen || isComposing || handles.contains(where: message.intersects) ? [] : handles
    }

    private var message: CGRect {
        FoldGeometryAdapter.bannerArea(in: layout, snapshot: snapshot, hasSwapButton: hasSwapButton)
    }

    private func message(over picture: CGRect) -> CGRect {
        let sides = snapshot.coveredSides(of: picture)
        let top = min(picture.height, max(0, max(snapshot.safeArea.top + snapshot.badgeRow, 8) - picture.minY))
        return CGRect(
            x: picture.minX + sides.leading,
            y: picture.minY + top,
            width: picture.width - sides.leading - sides.trailing,
            height: picture.height - top
        )
    }

    var buttons: CGRect {
        panel == nil
            ? FoldGeometryAdapter.buttonsFrame(in: layout, snapshot: snapshot, hasSwapButton: hasSwapButton) : .null
    }

    func frame(of surface: SessionSurface) -> CGRect? {
        if let panel {
            return switch surface {
            case .picture: panel.picture
            case .answerPanel: panel.panel
            case .trackpad, .keys, .shortcutBar, .splitDivider: nil
            }
        }
        return switch surface {
        case .picture: layout.videoFrame
        case .trackpad: layout.trackpadFrame
        case .keys: keys?.frame
        case .shortcutBar: layout.shortcutBarFrame
        case .splitDivider: layout.dividerFrame
        case .answerPanel: nil
        }
    }

    func frame(of overlay: SessionOverlay) -> CGRect? {
        if let panel { frame(of: overlay, beside: panel) } else { frameWithoutPanel(of: overlay) }
    }

    private func frame(of overlay: SessionOverlay, beside panel: ApprovalPlacement) -> CGRect? {
        switch overlay {
        case .message: panelKeepsMessages && !panel.coversPicture ? message(over: panel.picture) : nil
        case .microphoneBadge: FoldGeometryAdapter.microphoneBadge(in: snapshot)
        default: nil
        }
    }

    private func frameWithoutPanel(of overlay: SessionOverlay) -> CGRect? {
        switch overlay {
        case .guideCard: guideCard
        case .message: message
        case .speedCard: speedCard
        case .composition: composition
        case .firstHandle: handles.first
        case .secondHandle: handles.count > 1 ? handles[1] : nil
        case .keyboardSwap: keyboardSwap
        case .toolButton: .square(at: toolCenter, side: FoldGeometryAdapter.toolButtonSize)
        case .openTools: toolFan ?? toolList
        case .gamepad: gamepad?.area
        case .microphoneBadge: FoldGeometryAdapter.microphoneBadge(in: snapshot)
        }
    }

    var topRow: CGFloat {
        panel == nil ? FoldGeometryAdapter.topRow(of: layout, snapshot: snapshot) : 0
    }

    var gamepad: GamepadLayout? {
        guard snapshot.hasGamepad, panel == nil else {
            return nil
        }
        return GamepadLayout(
            area: FoldGeometryAdapter.gamepadArea(of: layout, snapshot: snapshot),
            reserved: [.square(at: toolCenter, side: FoldGeometryAdapter.toolButtonSize)],
            moves: gamepadMoves
        )
    }

    private var guideCard: CGRect? {
        layout.trackpadFrame.flatMap { snapshot.hasGamepad ? nil : $0 }.map { trackpad in
            let insets = FoldGeometryAdapter.guideCardInsets(
                in: layout,
                snapshot: snapshot,
                hasSwapButton: hasSwapButton
            )
            let bottom = handles.filter(trackpad.intersects).map(\.minY).min() ?? trackpad.maxY
            return CGRect(
                x: trackpad.minX + insets.leading,
                y: trackpad.minY,
                width: trackpad.width - insets.leading - insets.trailing,
                height: bottom - trackpad.minY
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
