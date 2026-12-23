import CoreGraphics
import SwiftUI

enum DeviceHingePosture: Equatable, Sendable {
    case unavailable
    case closed
    case partiallyOpen
    case fullyOpen
}

enum FoldCreaseOrientation: Equatable, Sendable {
    case horizontal
    case vertical
}

struct FoldDivisionRegion: Equatable, Sendable {
    let frame: CGRect
    let isActive: Bool

    var orientation: FoldCreaseOrientation {
        frame.width >= frame.height ? .horizontal : .vertical
    }
}

struct FoldObservation: Equatable, Sendable {
    let hingePosture: DeviceHingePosture
    let hingeAngleDegrees: Double?
    let divisionRegion: FoldDivisionRegion?

    static let unavailable = Self(
        hingePosture: .unavailable,
        hingeAngleDegrees: nil,
        divisionRegion: nil
    )

    func inScreenSpace(_ safeArea: EdgeInsets) -> Self {
        Self(
            hingePosture: hingePosture,
            hingeAngleDegrees: hingeAngleDegrees,
            divisionRegion: divisionRegion.map { region in
                FoldDivisionRegion(
                    frame: region.frame.offsetBy(dx: safeArea.leading, dy: safeArea.top),
                    isActive: region.isActive
                )
            }
        )
    }
}

struct FoldGeometrySnapshot: Equatable, Sendable {
    let containerSize: CGSize
    var safeArea = EdgeInsets()
    var observation = FoldObservation.unavailable
    var view = ScreenView.split
    var isKeyboardShown = true
    var isPad = false
    var pictureAspect: CGFloat = 16.0 / 10.0
    var pictureShare = SplitPictureShare.standard
}

enum SplitPictureShare {
    static let standard = 0.6
    static let range = 0.45 ... 0.73

    static func clamped(_ share: Double) -> Double {
        min(max(share, range.lowerBound), range.upperBound)
    }
}

enum WorkspacePose: Equatable, Sendable {
    case full
    case split
    case tabletop(creaseFrame: CGRect)
    case vertical(creaseFrame: CGRect)
}

struct WorkspaceLayoutRects: Equatable, Sendable {
    let pose: WorkspacePose
    let videoFrame: CGRect
    var keyboard: KeyboardPlacement?
    var trackpadFrame: CGRect?
    var creaseFrame: CGRect?
    var canResizePicture = false

    var controlFrames: [CGRect] {
        (keyboard?.panels ?? []) + [trackpadFrame].compactMap(\.self)
    }

    var hasZeroOverlap: Bool {
        let regions = pose == .full ? [videoFrame] : [videoFrame] + controlFrames
        for (index, region) in regions.enumerated() {
            if regions[(index + 1)...].contains(where: { $0.intersects(region) }) {
                return false
            }
            if let creaseFrame, region.intersects(creaseFrame) {
                return false
            }
        }
        return true
    }

    func displaySize(on containerSize: CGSize) -> CGSize {
        pose == .full ? containerSize : videoFrame.size
    }

    var uncoveredBand: ClosedRange<CGFloat>? {
        guard pose == .full, let keyboard, keyboard.frame.minY < videoFrame.maxY else {
            return nil
        }
        return 48 ... max(48, keyboard.frame.minY - 30)
    }

    func fitsInside(_ containerSize: CGSize) -> Bool {
        let bounds = CGRect(origin: .zero, size: containerSize).insetBy(dx: -0.5, dy: -0.5)
        return ([videoFrame] + controlFrames).allSatisfy { region in
            region.width > 0 && region.height > 0 && bounds.contains(region)
        }
    }
}

enum FoldGeometryAdapter {
    static let toolButtonSize: CGFloat = 52
    static let toolButtonInset: CGFloat = 12
    static let toolButtonReach = toolButtonSize + toolButtonInset * 2

    private static let creaseClearance: CGFloat = 6
    private static let minimumTrackpadHeight: CGFloat = 120
    private static let halvesAspect: CGFloat = 1.3
    private static let wideKeyboardWidth: CGFloat = 600
    private static let resizableWidth: CGFloat = 1000
    private static let halfShare: CGFloat = 0.31
    private static let widestHalf: CGFloat = 420
    private static let floatingMargin: CGFloat = 8

    static func resolvePose(from snapshot: FoldGeometrySnapshot) -> WorkspacePose {
        let size = snapshot.containerSize
        guard snapshot.view == .split, canSplit(snapshot) else {
            return .full
        }
        guard let crease = activeClippedCrease(from: snapshot) else {
            return .split
        }
        switch crease.orientation {
        case .horizontal where isTabletopPosture(snapshot.observation) && canFitTabletop(crease.frame, in: size):
            return .tabletop(creaseFrame: crease.frame)
        case .vertical where isVerticalSplitPosture(snapshot.observation) && canFitVertical(crease.frame, in: size):
            return .vertical(creaseFrame: crease.frame)
        case .horizontal, .vertical:
            return .split
        }
    }

    static func canSplit(_ snapshot: FoldGeometrySnapshot) -> Bool {
        let size = snapshot.containerSize
        return snapshot.isPad || size.height >= size.width || snapshot.observation.divisionRegion != nil
    }

    static func computeLayout(for snapshot: FoldGeometrySnapshot) -> WorkspaceLayoutRects {
        let screen = CGRect(origin: .zero, size: snapshot.containerSize)
        switch resolvePose(from: snapshot) {
        case .full:
            return fullLayout(in: screen, snapshot: snapshot)
        case .split:
            let crease = activeClippedCrease(from: snapshot)?.frame
            let bounds = crease.map { largestCreaseFreeRegion(for: $0, in: screen) } ?? belowTopInset(snapshot)
            return splitLayout(in: bounds, crease: crease, snapshot: snapshot)
        case let .tabletop(crease):
            let top = min(snapshot.safeArea.top, crease.minY - creaseClearance - 1)
            let controls = CGRect(
                x: 0,
                y: ceil(crease.maxY + creaseClearance),
                width: screen.width,
                height: screen.maxY - ceil(crease.maxY + creaseClearance)
            )
            return withControls(
                in: controls,
                snapshot: snapshot,
                layout: WorkspaceLayoutRects(
                    pose: .tabletop(creaseFrame: crease),
                    videoFrame: CGRect(
                        x: 0,
                        y: top,
                        width: screen.width,
                        height: floor(crease.minY - creaseClearance) - top
                    ),
                    creaseFrame: crease
                )
            )
        case let .vertical(crease):
            let top = snapshot.safeArea.top
            let trailing = ceil(crease.maxX + creaseClearance)
            return withControls(
                in: CGRect(x: trailing, y: top, width: screen.maxX - trailing, height: screen.maxY - top),
                snapshot: snapshot,
                layout: WorkspaceLayoutRects(
                    pose: .vertical(creaseFrame: crease),
                    videoFrame: CGRect(
                        x: 0,
                        y: top,
                        width: floor(crease.minX - creaseClearance),
                        height: screen.maxY - top
                    ),
                    creaseFrame: crease
                )
            )
        }
    }

    static func toolButtonCenter(for layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> CGPoint {
        let reach = toolButtonSize / 2 + toolButtonInset
        let size = snapshot.containerSize
        let lowest = size.height - snapshot.safeArea.bottom - reach
        let hasHalves = layout.keyboard?.arrangement == .halves
        if layout.pose != .full, let trackpad = layout.trackpadFrame {
            return CGPoint(
                x: trackpad.maxX - reach,
                y: hasHalves ? trackpad.minY + reach : min(trackpad.maxY - reach, lowest)
            )
        }
        if hasHalves {
            return CGPoint(x: size.width / 2, y: lowest)
        }
        let isFull = layout.pose == .full
        return CGPoint(
            x: layout.videoFrame.maxX - reach - (isFull ? snapshot.safeArea.trailing : 0),
            y: min(layout.videoFrame.maxY - reach, lowest)
        )
    }

    static func activeDivisionRegion(in proxy: GeometryProxy) -> FoldDivisionRegion? {
        #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                let regions = proxy.reservedRegions(kind: .division)
                guard let active = regions.first(where: { $0.isActive && !$0.frame.isEmpty }) else {
                    return nil
                }
                return FoldDivisionRegion(frame: active.frame, isActive: active.isActive)
            }
        #endif
        return nil
    }

    private static func belowTopInset(_ snapshot: FoldGeometrySnapshot) -> CGRect {
        let top = min(snapshot.safeArea.top, snapshot.containerSize.height / 2)
        return CGRect(
            x: 0,
            y: top,
            width: snapshot.containerSize.width,
            height: snapshot.containerSize.height - top
        )
    }

    private struct SplitRegions {
        let picture: CGRect
        let controls: CGRect
        let canResize: Bool
    }

    private static func splitRegions(
        in bounds: CGRect,
        crease: CGRect?,
        snapshot: FoldGeometrySnapshot
    ) -> SplitRegions {
        let canResize = crease == nil && bounds.width >= resizableWidth && bounds.width > bounds.height
        let natural = bounds.width / max(snapshot.pictureAspect, 0.1)
        let height = canResize
            ? snapshot.containerSize.height * SplitPictureShare.clamped(snapshot.pictureShare)
            : min(natural, bounds.height / 2)
        let (picture, controls) = bounds.divided(atDistance: floor(height), from: .minYEdge)
        return SplitRegions(picture: picture, controls: controls, canResize: canResize)
    }

    private static func splitLayout(
        in bounds: CGRect,
        crease: CGRect?,
        snapshot: FoldGeometrySnapshot
    ) -> WorkspaceLayoutRects {
        let regions = splitRegions(in: bounds, crease: crease, snapshot: snapshot)
        guard regions.controls.height >= minimumTrackpadHeight, regions.controls.width >= minimumTrackpadHeight else {
            return WorkspaceLayoutRects(pose: .split, videoFrame: bounds, creaseFrame: crease)
        }
        return withControls(
            in: regions.controls,
            snapshot: snapshot,
            layout: WorkspaceLayoutRects(
                pose: .split,
                videoFrame: regions.picture,
                creaseFrame: crease,
                canResizePicture: regions.canResize
            )
        )
    }

    private static func withControls(
        in controls: CGRect,
        snapshot: FoldGeometrySnapshot,
        layout: WorkspaceLayoutRects
    ) -> WorkspaceLayoutRects {
        var result = layout
        guard snapshot.isKeyboardShown else {
            result.trackpadFrame = controls
            return result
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
            return result
        }
        let keyboard = stackedKeyboard(in: controls, snapshot: snapshot)
        guard controls.height - keyboard.frame.height >= minimumTrackpadHeight else {
            result.keyboard = KeyboardPlacement(
                arrangement: keyboard.arrangement,
                panels: [controls],
                bottomInset: keyboard.bottomInset
            )
            return result
        }
        result.keyboard = keyboard
        result.trackpadFrame = controls.divided(atDistance: keyboard.frame.height, from: .maxYEdge).remainder
        return result
    }

    private static func stackedKeyboard(in controls: CGRect, snapshot: FoldGeometrySnapshot) -> KeyboardPlacement {
        let isWide = controls.width >= wideKeyboardWidth
        let rows: CGFloat = isWide ? 5 : 6
        let trackpadHeight: CGFloat = isWide ? 180 : 202
        let inset = controls.maxY >= snapshot.containerSize.height ? snapshot.safeArea.bottom : 0
        let pitch = floor((controls.height - inset - trackpadHeight) / rows)
        let height = min(max(pitch, 38), isWide ? 58 : 54) * rows + 2 + inset
        return KeyboardPlacement(
            arrangement: isWide ? .joined : .block,
            panels: [controls.divided(atDistance: height, from: .maxYEdge).slice],
            bottomInset: inset
        )
    }

    private static func fullLayout(in screen: CGRect, snapshot: FoldGeometrySnapshot) -> WorkspaceLayoutRects {
        var result = WorkspaceLayoutRects(pose: .full, videoFrame: screen)
        guard snapshot.isKeyboardShown else {
            return result
        }
        guard screen.width >= wideKeyboardWidth else {
            let controls = splitRegions(in: belowTopInset(snapshot), crease: nil, snapshot: snapshot).controls
            let keyboard = stackedKeyboard(in: controls, snapshot: snapshot)
            result.keyboard = keyboard
            return WorkspaceLayoutRects(
                pose: .full,
                videoFrame: CGRect(x: 0, y: 0, width: screen.width, height: keyboard.frame.minY),
                keyboard: keyboard
            )
        }
        let half = halfWidth(for: snapshot)
        let height = min(max(floor(screen.height / 10), 34), 57) * 5 + 2
        let top = screen.maxY - max(snapshot.safeArea.bottom, floatingMargin) - height
        let leading = max(snapshot.safeArea.leading, floatingMargin)
        let trailing = screen.maxX - max(snapshot.safeArea.trailing, floatingMargin) - half
        result.keyboard = KeyboardPlacement(
            arrangement: .halves,
            panels: [leading, trailing].map { CGRect(x: $0, y: top, width: half, height: height) }
        )
        return result
    }

    private static func halfWidth(for snapshot: FoldGeometrySnapshot) -> CGFloat {
        let narrowest: CGFloat = snapshot.isPad ? 312 : 264
        return floor(min(max(snapshot.containerSize.width * halfShare, narrowest), widestHalf))
    }

    private static func isTabletopPosture(_ observation: FoldObservation) -> Bool {
        observation.hingePosture == .partiallyOpen
            || observation.hingeAngleDegrees.map { (45.0 ... 155.0).contains($0) } == true
    }

    private static func isVerticalSplitPosture(_ observation: FoldObservation) -> Bool {
        observation.hingePosture == .partiallyOpen || observation.hingePosture == .fullyOpen
    }

    private static func canFitTabletop(_ crease: CGRect, in size: CGSize) -> Bool {
        crease.minY - creaseClearance >= 90
            && size.height - crease.maxY - creaseClearance >= 130
            && size.width >= 240
    }

    private static func canFitVertical(_ crease: CGRect, in size: CGSize) -> Bool {
        crease.minX - creaseClearance >= 170
            && size.width - crease.maxX - creaseClearance >= 170
            && size.height >= 240
    }

    private static func activeClippedCrease(from snapshot: FoldGeometrySnapshot) -> FoldDivisionRegion? {
        guard let division = snapshot.observation.divisionRegion, division.isActive, !division.frame.isEmpty else {
            return nil
        }
        let clipped = division.frame.intersection(CGRect(origin: .zero, size: snapshot.containerSize))
        guard !clipped.isNull, !clipped.isEmpty else {
            return nil
        }
        return FoldDivisionRegion(frame: clipped, isActive: true)
    }

    private static func largestCreaseFreeRegion(for crease: CGRect, in screen: CGRect) -> CGRect {
        let regions = [creaseClearance, 0].map { clearance in
            let kept = crease.insetBy(dx: -clearance, dy: -clearance)
            let candidates = [
                CGRect(x: 0, y: 0, width: floor(kept.minX), height: screen.height),
                CGRect(x: ceil(kept.maxX), y: 0, width: screen.width - ceil(kept.maxX), height: screen.height),
                CGRect(x: 0, y: 0, width: screen.width, height: floor(kept.minY)),
                CGRect(x: 0, y: ceil(kept.maxY), width: screen.width, height: screen.height - ceil(kept.maxY))
            ].filter { $0.size.width > 0 && $0.size.height > 0 }
            return candidates.max { $0.width * $0.height < $1.width * $1.height }
        }
        return regions.compactMap(\.self).first ?? .zero
    }
}
