import CoreGraphics

extension FoldGeometryAdapter {
    static let swapButtonSize: CGFloat = 44
    static let swapButtonMargin: CGFloat = 4
    private static let keyRowHeight: CGFloat = 46
    private static let lowTrackpadHeight: CGFloat = 120
    private static let sideKeysWidth: CGFloat = 264
    private static let wideControls: CGFloat = 1000
    private static let barHeight: CGFloat = 48

    static func swapButtonCenter(
        from toolButton: CGPoint,
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot
    ) -> CGPoint {
        let distance = (toolButtonSize + swapButtonSize) / 2 + toolListGap
        let isAtTop = layout.trackpadFrame.map { toolButton.y < $0.midY } ?? false
        let inLine = CGPoint(x: toolButton.x, y: toolButton.y + (isAtTop ? distance : -distance))
        let touchArea = CGRect.square(at: inLine, side: swapButtonSize + 2 * swapButtonMargin)
        let room = side(of: toolButton, in: snapshot).intersection(layout.trackpadFrame ?? .infinite)
        guard !room.contains(touchArea) else {
            return inLine
        }
        return CGPoint(x: toolButton.x + (snapshot.isLeftHanded ? distance : -distance), y: toolButton.y)
    }

    static func likelyPhoneKeyboardHeight(for size: CGSize, isPad: Bool) -> CGFloat {
        let isLandscape = size.width > size.height
        let share = switch (isPad, isLandscape) {
        case (false, false): 0.385
        case (false, true): 0.525
        case (true, false): 0.28
        case (true, true): 0.49
        }
        return (size.height * share).rounded()
    }

    static func phoneKeyboardLayout(coveredHeight: CGFloat, snapshot: FoldGeometrySnapshot) -> WorkspaceLayoutRects {
        var withMacKeys = snapshot
        withMacKeys.isKeyboardShown = true
        withMacKeys.phoneKeyboardHeight = nil
        withMacKeys.zoom = 1
        let base = computeLayout(for: withMacKeys)
        let inset = max(coveredHeight, snapshot.safeArea.bottom)
        let keysTop = snapshot.containerSize.height - inset
        let showsTrackpad = snapshot.view == .split
            || leavesTrackpad(above: keysTop - keyRowHeight, snapshot: snapshot)
        guard base.pose != .full, showsTrackpad, let controls = base.controlArea else {
            return fullLayout(abovePhoneKeysAt: keysTop, inset: inset, snapshot: snapshot)
        }
        let isWide = controls.width >= wideControls && controls.minY + lowTrackpadHeight + keyRowHeight > keysTop
        let trackpadBottom = isWide ? keysTop : keysTop - keyRowHeight
        let canCoverPicture = controls.minY >= base.videoFrame.maxY && base.creaseFrame == nil
        let needed = lowTrackpadHeight + (snapshot.showsShortcutBar ? barHeight : 0)
        let top = canCoverPicture ? min(controls.minY, trackpadBottom - needed) : controls.minY
        let free = CGRect(x: controls.minX, y: top, width: controls.width, height: max(0, trackpadBottom - top))
        let layout = withPhoneKeys(in: free, isWide: isWide, inset: inset, snapshot: snapshot, layout: base)
        return grownWithZoom(layout, snapshot: snapshot)
    }

    private static func withPhoneKeys(
        in free: CGRect,
        isWide: Bool,
        inset: CGFloat,
        snapshot: FoldGeometrySnapshot,
        layout: WorkspaceLayoutRects
    ) -> WorkspaceLayoutRects {
        var result = layout
        result.canResizePicture = false
        guard !isWide else {
            let (left, rest) = free.divided(atDistance: sideKeysWidth, from: .minXEdge)
            let (right, middle) = rest.divided(atDistance: sideKeysWidth, from: .maxXEdge)
            (result.shortcutBarFrame, result.trackpadFrame) = barAndTrackpad(in: middle, snapshot: snapshot)
            result.keyboard = KeyboardPlacement(
                arrangement: .sides,
                panels: [left, right].map { $0.extendedDown(by: inset) },
                bottomInset: inset
            )
            return result
        }
        result.keyboard = keyRow(
            top: snapshot.containerSize.height - inset - keyRowHeight,
            inset: inset,
            snapshot: snapshot
        )
        (result.shortcutBarFrame, result.trackpadFrame) = barAndTrackpad(in: free, snapshot: snapshot)
        return result
    }

    private static func barAndTrackpad(in free: CGRect, snapshot: FoldGeometrySnapshot) -> (CGRect?, CGRect?) {
        guard free.height >= lowTrackpadHeight else {
            let hasRoom = snapshot.showsShortcutBar && free.height >= barHeight
            return (hasRoom ? free.divided(atDistance: barHeight, from: .maxYEdge).slice : nil, nil)
        }
        guard snapshot.showsShortcutBar, free.height >= lowTrackpadHeight + barHeight else {
            return (nil, free)
        }
        let (bar, trackpad) = free.divided(atDistance: barHeight, from: .minYEdge)
        return (bar, trackpad)
    }

    private static func fullLayout(
        abovePhoneKeysAt keysTop: CGFloat,
        inset: CGFloat,
        snapshot: FoldGeometrySnapshot
    ) -> WorkspaceLayoutRects {
        let screen = CGRect(origin: .zero, size: snapshot.containerSize)
        let row = keyRow(top: keysTop - keyRowHeight, inset: inset, snapshot: snapshot)
        let free = CGRect(
            x: 0,
            y: snapshot.safeArea.top,
            width: screen.width,
            height: row.frame.minY - snapshot.safeArea.top
        )
        let pictureHeight = min(screen.width / max(snapshot.pictureAspect, 0.1), screen.height)
        return WorkspaceLayoutRects(
            pose: .full,
            videoFrame: pictureHeight <= free.height ? free : screen,
            keyboard: row
        )
    }

    private static func keyRow(top: CGFloat, inset: CGFloat, snapshot: FoldGeometrySnapshot) -> KeyboardPlacement {
        KeyboardPlacement(
            arrangement: .row,
            panels: [CGRect(x: 0, y: top, width: snapshot.containerSize.width, height: keyRowHeight + inset)],
            bottomInset: inset,
            leftInset: snapshot.safeArea.leading,
            rightInset: snapshot.safeArea.trailing
        )
    }
}

private extension CGRect {
    func extendedDown(by distance: CGFloat) -> CGRect {
        CGRect(x: minX, y: minY, width: width, height: height + distance)
    }
}
