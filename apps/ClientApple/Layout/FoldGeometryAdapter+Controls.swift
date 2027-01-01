import CoreGraphics

extension FoldGeometryAdapter {
    static let minimumTrackpadHeight: CGFloat = 120
    private static let trackpadWorthShowing: CGFloat = 160
    private static let halvesAspect: CGFloat = 1.3
    private static let wideKeyboardWidth: CGFloat = 600
    private static let resizableWidth: CGFloat = 1000
    private static let halfShare: CGFloat = 0.31
    private static let widestHalf: CGFloat = 420
    private static let floatingMargin: CGFloat = 8
    private static let shortcutBarHeight: CGFloat = 48
    private static let toolButtonLane: CGFloat = 100
    private static let shortestRow: CGFloat = 38
    private static let shortestHalfRow: CGFloat = 34
    private static let keyboardTopInset: CGFloat = 2

    private struct SplitRegions {
        let picture: CGRect
        let controls: CGRect
        let canResize: Bool
    }

    private static func canResize(_ bounds: CGRect) -> Bool {
        bounds.width >= resizableWidth && bounds.width > bounds.height
    }

    private static func neededControls(in bounds: CGRect, snapshot: FoldGeometrySnapshot) -> CGFloat {
        if snapshot.hasGamepad {
            let height = bounds.width >= wideKeyboardWidth + 2 * GamepadLayout.sideMargin
                ? GamepadLayout.sideHeight : GamepadLayout.uprightHeight
            return height + snapshot.safeArea.bottom
        }
        let bar = snapshot.showsShortcutBar ? shortcutBarHeight : 0
        guard snapshot.isKeyboardShown else {
            return minimumTrackpadHeight + bar
        }
        if canResize(bounds) {
            let halves = 5 * shortestHalfRow + keyboardTopInset + snapshot.safeArea.bottom
            return max(halves, minimumTrackpadHeight) + bar
        }
        let rows: CGFloat = bounds.width >= wideKeyboardWidth ? 5 : 6
        return rows * shortestRow + keyboardTopInset + snapshot.safeArea.bottom + minimumTrackpadHeight + bar
    }

    private static func splitRegions(
        in bounds: CGRect,
        crease: CGRect?,
        snapshot: FoldGeometrySnapshot
    ) -> SplitRegions {
        let canResize = crease == nil && canResize(bounds)
        let wanted = canResize
            ? snapshot.containerSize.height * SplitPictureShare.clamped(snapshot.pictureShare)
            : min(bounds.width / max(snapshot.pictureAspect, 0.1), bounds.height / 2)
        let free = max(bounds.height - neededControls(in: bounds, snapshot: snapshot), bounds.height / 3)
        let height = min(wanted, free)
        let (picture, controls) = bounds.divided(atDistance: floor(height), from: .minYEdge)
        return SplitRegions(picture: picture, controls: controls, canResize: canResize)
    }

    static func splitLayout(
        in bounds: CGRect,
        crease: CGRect?,
        snapshot: FoldGeometrySnapshot
    ) -> WorkspaceLayoutRects {
        let regions = splitRegions(in: bounds, crease: crease, snapshot: snapshot)
        guard regions.controls.height >= minimumTrackpadHeight, regions.controls.width >= minimumTrackpadHeight else {
            return WorkspaceLayoutRects(pose: .split, videoFrame: bounds, creaseFrame: crease)
        }
        let layout = withControls(
            in: regions.controls,
            snapshot: snapshot,
            layout: WorkspaceLayoutRects(
                pose: .split,
                videoFrame: regions.picture,
                creaseFrame: crease,
                canResizePicture: regions.canResize
            )
        )
        return grownWithZoom(layout, snapshot: snapshot)
    }

    static func withControls(
        in controls: CGRect,
        snapshot: FoldGeometrySnapshot,
        layout: WorkspaceLayoutRects
    ) -> WorkspaceLayoutRects {
        var result = layout
        guard snapshot.isKeyboardShown else {
            result.trackpadFrame = controls
            return withShortcutBar(result, snapshot: snapshot)
        }
        if controls.width >= resizableWidth, controls.width > controls.height * halvesAspect {
            let half = halfWidth(for: snapshot)
            let (left, rest) = controls.divided(atDistance: half, from: .minXEdge)
            let (right, trackpad) = rest.divided(atDistance: half, from: .maxXEdge)
            result.keyboard = KeyboardPlacement(
                arrangement: .halves,
                panels: [left, right],
                bottomInset: snapshot.safeArea.bottom
            )
            result.trackpadFrame = trackpad
            return withShortcutBar(result, snapshot: snapshot)
        }
        let minimum = minimumPad(in: controls, snapshot: snapshot)
        let keyboard = stackedKeyboard(in: controls, snapshot: snapshot, reserved: minimum)
        guard controls.height - keyboard.frame.height >= minimum else {
            let (bar, panel) = controls.divided(
                atDistance: snapshot.showsShortcutBar ? shortcutBarHeight : 0,
                from: .minYEdge
            )
            result.shortcutBarFrame = snapshot.showsShortcutBar ? bar : nil
            result.keyboard = KeyboardPlacement(
                arrangement: keyboard.arrangement,
                panels: [panel],
                bottomInset: keyboard.bottomInset,
                leftInset: keyboard.leftInset,
                rightInset: keyboard.rightInset
            )
            return result
        }
        result.keyboard = keyboard
        result.trackpadFrame = controls.divided(atDistance: keyboard.frame.height, from: .maxYEdge).remainder
        return withShortcutBar(result, snapshot: snapshot)
    }

    private static func withShortcutBar(
        _ layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot
    ) -> WorkspaceLayoutRects {
        guard snapshot.showsShortcutBar, let trackpad = layout.trackpadFrame else {
            return layout
        }
        var result = layout
        let (bar, rest) = trackpad.divided(atDistance: shortcutBarHeight, from: .minYEdge)
        result.shortcutBarFrame = bar
        result.trackpadFrame = rest
        return result
    }

    private static func minimumPad(in controls: CGRect, snapshot: FoldGeometrySnapshot) -> CGFloat {
        guard snapshot.opensTabletopDeck else { return minimumTrackpadHeight }
        let bar = snapshot.showsShortcutBar ? shortcutBarHeight : 0
        let rows: CGFloat = controls.width >= wideKeyboardWidth ? 5 : 6
        let available = controls.height - snapshot.safeArea.bottom - keyboardTopInset - rows * shortestHalfRow
        return min(max(available, 48 + bar), 90 + bar)
    }

    private static func stackedKeyboard(
        in controls: CGRect, snapshot: FoldGeometrySnapshot, reserved: CGFloat? = nil
    ) -> KeyboardPlacement {
        let isWide = controls.width >= wideKeyboardWidth
        let rows: CGFloat = isWide ? 5 : 6
        let trackpadHeight: CGFloat = isWide ? 180 : 202
        let inset = controls.maxY >= snapshot.containerSize.height ? snapshot.safeArea.bottom : 0
        let pitch = floor((controls.height - inset - trackpadHeight) / rows)
        var row = min(max(pitch, shortestRow), isWide ? 58 : 54)
        if let reserved, snapshot.opensTabletopDeck {
            let free = controls.height - inset - keyboardTopInset - reserved
            row = max(shortestHalfRow, min(row, floor(free / rows)))
        }
        let height = row * rows + keyboardTopInset + inset
        let sides = snapshot.coveredSides(of: controls)
        return KeyboardPlacement(
            arrangement: isWide ? .joined : .block,
            panels: [controls.divided(atDistance: height, from: .maxYEdge).slice],
            bottomInset: inset,
            leftInset: sides.leading,
            rightInset: sides.trailing
        )
    }

    static func fullLayout(in screen: CGRect, snapshot: FoldGeometrySnapshot) -> WorkspaceLayoutRects {
        var result = WorkspaceLayoutRects(pose: .full, videoFrame: screen)
        guard snapshot.isKeyboardShown else {
            return result
        }
        let half = halfWidth(for: snapshot)
        let leading = max(snapshot.safeArea.leading, floatingMargin)
        let trailing = screen.maxX - max(snapshot.safeArea.trailing, floatingMargin) - half
        guard trailing - leading - half >= toolButtonLane else {
            return fullLayoutAboveKeys(in: screen, snapshot: snapshot)
        }
        let height = min(max(floor(screen.height / 10), 34), 57) * 5 + 2
        let top = screen.maxY - max(snapshot.safeArea.bottom, floatingMargin) - height
        result.keyboard = KeyboardPlacement(
            arrangement: .halves,
            panels: [leading, trailing].map { CGRect(x: $0, y: top, width: half, height: height) }
        )
        if snapshot.showsShortcutBar {
            result.shortcutBarFrame = CGRect(
                x: leading + half,
                y: top,
                width: trailing - leading - half,
                height: shortcutBarHeight
            )
        }
        return result
    }

    private static func fullLayoutAboveKeys(
        in screen: CGRect,
        snapshot: FoldGeometrySnapshot
    ) -> WorkspaceLayoutRects {
        let bounds = belowTopInset(snapshot)
        let controls = splitRegions(in: bounds, crease: nil, snapshot: snapshot).controls
        let keyboard = stackedKeyboard(in: controls, snapshot: snapshot)
        guard !leavesTrackpad(above: keyboard.frame.minY, snapshot: snapshot) else {
            return splitLayout(in: bounds, crease: nil, snapshot: snapshot)
        }
        let free = CGRect(x: 0, y: 0, width: screen.width, height: keyboard.frame.minY)
        let (bar, picture) = free.divided(
            atDistance: snapshot.showsShortcutBar ? shortcutBarHeight : 0,
            from: .maxYEdge
        )
        return WorkspaceLayoutRects(
            pose: .full,
            videoFrame: picture,
            keyboard: keyboard,
            shortcutBarFrame: snapshot.showsShortcutBar ? bar : nil
        )
    }

    static func leavesTrackpad(above keysTop: CGFloat, snapshot: FoldGeometrySnapshot) -> Bool {
        let picture = snapshot.containerSize.width / max(snapshot.pictureAspect, 0.1)
        return activeClippedCrease(from: snapshot) == nil
            && keysTop - snapshot.safeArea.top - picture >= trackpadWorthShowing
    }

    private static func halfWidth(for snapshot: FoldGeometrySnapshot) -> CGFloat {
        let narrowest: CGFloat = snapshot.isPad ? 312 : 264
        return floor(min(max(snapshot.containerSize.width * halfShare, narrowest), widestHalf))
    }
}
