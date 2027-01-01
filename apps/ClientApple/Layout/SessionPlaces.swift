import CoreGraphics
import CoreProtocol
import SwiftUI

enum SessionSurface: String, CaseIterable, Sendable {
    case picture
    case trackpad
    case keys
    case shortcutBar
    case splitDivider
    case answerPanel
    case blockedPanel
}

enum SessionOverlay: String, CaseIterable, Sendable {
    case guideCard
    case message
    case speedCard
    case composition
    case passwordBar
    case firstHandle
    case secondHandle
    case keyboardSwap
    case toolButton
    case zoomPill
    case fitPill
    case openTools
    case gamepad
    case microphoneBadge
}

struct SessionPlaces: Equatable, Sendable {
    let layout: WorkspaceLayoutRects
    let snapshot: FoldGeometrySnapshot
    var panel: ApprovalPlacement?
    var block: InputBlockReason?
    var panelKeepsMessages = false
    var canSwapKeyboard = false
    var pulledKeys: KeyboardPlacement?
    var isSpeedCardOpen = false
    var isComposing = false
    var isPasswordBarOpen = false
    var isPasswordBarExpanded = false
    var hasSpeedSentence = false
    var gamepadMoves: GamepadLayout.Moves = [:]
    var guideCardHeight: CGFloat?
    var messageHeight: CGFloat?
    var keepsPictureFree = false
    var hasFitPill = false

    private var toolCenter: CGPoint {
        FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
    }

    var hasSwapButton: Bool {
        canSwapKeyboard && layout.keyboard != nil && !isSpeedCardOpen && panel == nil
    }

    var keys: KeyboardPlacement? {
        layout.keyboard ?? pulledKeys
    }

    private var handles: [CGRect] {
        let handles = FoldGeometryAdapter.handleFrames(in: layout, snapshot: snapshot)
        return isSpeedCardOpen || isComposing || isPasswordBarOpen || handles.contains(where: message.intersects)
            ? [] : handles
    }

    private var message: CGRect {
        messageSpot.area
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
            case .trackpad, .keys, .shortcutBar, .splitDivider, .blockedPanel: nil
            }
        }
        return switch surface {
        case .picture: layout.videoFrame
        case .trackpad: block == nil ? layout.trackpadFrame : nil
        case .keys: keys?.frame
        case .shortcutBar: layout.shortcutBarFrame
        case .splitDivider: layout.dividerFrame
        case .answerPanel: nil
        case .blockedPanel: blockedPlace?.frame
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
        case .passwordBar: passwordBar
        case .firstHandle, .secondHandle: handles.dropFirst(overlay == .firstHandle ? 0 : 1).first
        case .keyboardSwap: keyboardSwap
        case .toolButton: .square(at: toolCenter, side: FoldGeometryAdapter.toolButtonSize)
        case .zoomPill, .fitPill: overlay == .zoomPill ? zoomPill : fitPill
        case .openTools: toolList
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
        layout.trackpadFrame.flatMap { snapshot.hasGamepad || block != nil ? nil : $0 }.map { trackpad in
            let insets = FoldGeometryAdapter.guideCardInsets(
                in: layout,
                snapshot: snapshot,
                hasSwapButton: hasSwapButton
            )
            let row = guideCardHeight == nil ? nil : pillRow
            let below = (handles + [row].compactMap(\.self)).filter(trackpad.intersects)
            let bottom = below.map(\.minY).min() ?? trackpad.maxY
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

    private var passwordBar: CGRect? {
        guard isPasswordBarOpen else {
            return nil
        }
        let crease = FoldGeometryAdapter.keptCrease(in: snapshot)
        let bar = Self.avoidCrease(
            PasswordInputBarPlace.frame(in: layout, snapshot: snapshot, isExpanded: isPasswordBarExpanded),
            crease: crease
        )
        guard bar.intersects(buttons) else {
            return bar
        }
        let trimmed = snapshot.isLeftHanded
            ? bar.cut(from: buttons.maxX + PasswordInputBarPlace.edge, to: bar.maxX)
            : bar.cut(from: bar.minX, to: buttons.minX - PasswordInputBarPlace.edge)
        if trimmed.width >= PasswordInputBarPlace.minFieldWidth {
            return trimmed
        }
        let topLimit = snapshot.safeArea.top + PasswordInputBarPlace.edge
        let bottomLimit = snapshot.containerSize.height - snapshot.safeArea.bottom - PasswordInputBarPlace.gap
        let above = CGRect(
            x: bar.minX,
            y: buttons.minY - PasswordInputBarPlace.gap - bar.height,
            width: bar.width,
            height: bar.height
        )
        let below = CGRect(
            x: bar.minX,
            y: buttons.maxY + PasswordInputBarPlace.gap,
            width: bar.width,
            height: bar.height
        )
        if above.minY >= topLimit {
            let candidate = Self.avoidCrease(above, crease: crease)
            if !candidate.intersects(buttons) {
                return candidate
            }
        }
        if below.maxY <= bottomLimit {
            let candidate = Self.avoidCrease(below, crease: crease)
            if !candidate.intersects(buttons) {
                return candidate
            }
        }
        return Self.avoidCrease(above, crease: crease)
    }

    private static func avoidCrease(_ bar: CGRect, crease: FoldDivisionRegion?) -> CGRect {
        guard let crease, crease.frame.intersects(bar) else {
            return bar
        }
        switch crease.orientation {
        case .vertical:
            let left = bar.cut(from: bar.minX, to: crease.frame.minX)
            let right = bar.cut(from: crease.frame.maxX, to: bar.maxX)
            return right.width > left.width ? right : left
        case .horizontal:
            return bar.offsetBy(dx: 0, dy: crease.frame.minY - bar.maxY)
        }
    }
}

extension CGRect {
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
