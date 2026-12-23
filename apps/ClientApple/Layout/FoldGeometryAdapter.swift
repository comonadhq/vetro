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
    var isTrackpadLeading = false
}

enum SplitPictureShare {
    static let standard = 0.6
    static let range = 0.45 ... 0.75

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
    var keyboardFrame: CGRect?
    var trackpadFrame: CGRect?
    var creaseFrame: CGRect?
    var canResizePicture = false

    var controlFrames: [CGRect] {
        [keyboardFrame, trackpadFrame].compactMap(\.self)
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

    private static let creaseClearance: CGFloat = 6
    private static let minimumTrackpadHeight: CGFloat = 120
    private static let keyboardHeights: ClosedRange<CGFloat> = 200 ... 320
    private static let sideBySideWidth: CGFloat = 700
    private static let sideBySideAspect: CGFloat = 1.3
    private static let resizableWidth: CGFloat = 1000
    private static let floatingKeyboardMargin: CGFloat = 12
    private static let floatingKeyboardMaximumWidth: CGFloat = 720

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
            return WorkspaceLayoutRects(
                pose: .full,
                videoFrame: screen,
                keyboardFrame: snapshot.isKeyboardShown ? floatingKeyboardFrame(for: snapshot) : nil
            )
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
        if layout.pose != .full, let trackpad = layout.trackpadFrame {
            return CGPoint(x: trackpad.maxX - reach, y: trackpad.minY + reach)
        }
        let video = layout.videoFrame
        let isFull = layout.pose == .full
        let trailing = video.maxX - reach - (isFull ? snapshot.safeArea.trailing : 0)
        let bottom = video.maxY - reach - (isFull ? snapshot.safeArea.bottom : 0)
        guard isFull, let keyboard = layout.keyboardFrame, keyboard.maxX > trailing - reach else {
            return CGPoint(x: trailing, y: bottom)
        }
        return CGPoint(x: trailing, y: keyboard.minY - reach)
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

    private static func splitLayout(
        in bounds: CGRect,
        crease: CGRect?,
        snapshot: FoldGeometrySnapshot
    ) -> WorkspaceLayoutRects {
        let canResize = crease == nil && bounds.width >= resizableWidth && bounds.width > bounds.height
        let natural = bounds.width / max(snapshot.pictureAspect, 0.1)
        let pictureHeight = canResize
            ? snapshot.containerSize.height * SplitPictureShare.clamped(snapshot.pictureShare)
            : min(natural, bounds.height / 2)
        let height = floor(pictureHeight)
        let controls = CGRect(
            x: bounds.minX,
            y: bounds.minY + height,
            width: bounds.width,
            height: bounds.height - height
        )
        guard controls.height >= minimumTrackpadHeight, controls.width >= minimumTrackpadHeight else {
            return WorkspaceLayoutRects(pose: .split, videoFrame: bounds, creaseFrame: crease)
        }
        return withControls(
            in: controls,
            snapshot: snapshot,
            layout: WorkspaceLayoutRects(
                pose: .split,
                videoFrame: CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: height),
                creaseFrame: crease,
                canResizePicture: canResize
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
        if controls.width >= sideBySideWidth, controls.width > controls.height * sideBySideAspect {
            let trackpadWidth = floor(controls.width * 0.36)
            let keyboardWidth = controls.width - trackpadWidth
            let isLeading = snapshot.isTrackpadLeading
            result.trackpadFrame = CGRect(
                x: isLeading ? controls.minX : controls.minX + keyboardWidth,
                y: controls.minY,
                width: trackpadWidth,
                height: controls.height
            )
            result.keyboardFrame = CGRect(
                x: isLeading ? controls.minX + trackpadWidth : controls.minX,
                y: controls.minY,
                width: keyboardWidth,
                height: controls.height
            )
            return result
        }
        let keyboardHeight = floor(min(
            max(controls.height * 0.55, keyboardHeights.lowerBound),
            keyboardHeights.upperBound
        ))
        guard controls.height - keyboardHeight >= minimumTrackpadHeight else {
            result.keyboardFrame = controls
            return result
        }
        let (keyboard, trackpad) = controls.divided(atDistance: keyboardHeight, from: .minYEdge)
        result.keyboardFrame = keyboard
        result.trackpadFrame = trackpad
        return result
    }

    private static func floatingKeyboardFrame(for snapshot: FoldGeometrySnapshot) -> CGRect {
        let size = snapshot.containerSize
        let horizontalInset = max(snapshot.safeArea.leading, snapshot.safeArea.trailing) + floatingKeyboardMargin
        let width = min(floatingKeyboardMaximumWidth, max(1, size.width - horizontalInset * 2))
        let height = min(keyboardHeights.upperBound, max(1, size.height * 0.5))
        let bottom = max(snapshot.safeArea.bottom, floatingKeyboardMargin)
        return CGRect(
            x: ((size.width - width) / 2).rounded(),
            y: (size.height - bottom - height).rounded(),
            width: width,
            height: height
        )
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
