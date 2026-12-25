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
    var showsShortcutBar = false
    var phoneKeyboardHeight: CGFloat?
    var isLeftHanded = false
}

enum SplitPictureShare {
    static let standard = 0.6
    static let range = 0.45 ... 0.73

    static func clamped(_ share: Double) -> Double {
        min(max(share, range.lowerBound), range.upperBound)
    }

    static func moved(from start: Double, by points: CGFloat, in height: CGFloat) -> Double {
        clamped(start + points / max(height, 1))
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
    var shortcutBarFrame: CGRect?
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

    var dividerFrame: CGRect? {
        guard canResizePicture, let trackpadFrame else {
            return nil
        }
        return CGRect(x: trackpadFrame.midX - 60, y: trackpadFrame.minY, width: 120, height: 28)
    }

    func reachedShare(of stored: Double, in containerSize: CGSize) -> Double {
        min(stored, videoFrame.height / max(containerSize.height, 1))
    }

    func showsPointer(for setup: ScreenSetup) -> Bool {
        pose != .full || setup.routing(on: .picture) == .movesPointer
    }

    var controlArea: CGRect? {
        [shortcutBarFrame, trackpadFrame, keyboard?.frame].compactMap(\.self).reduce(nil) { $0?.union($1) ?? $1 }
    }

    var uncoveredBand: ClosedRange<CGFloat>? {
        let covering = [shortcutBarFrame, trackpadFrame, keyboard?.frame].compactMap(\.self)
            .filter(videoFrame.intersects)
        guard let controlsTop = covering.map(\.minY).min() else {
            return nil
        }
        let bubble = CompositionPlace.frame(in: self).flatMap { $0.intersects(videoFrame) ? $0.minY - 10 : nil }
        return 48 ... max(48, min(controlsTop - 30, bubble ?? controlsTop) - videoFrame.minY)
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
    static let toolListGap: CGFloat = 8
    private static let shortestToolList: CGFloat = 160

    private static let creaseClearance: CGFloat = 6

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
        if let coveredHeight = snapshot.phoneKeyboardHeight {
            return phoneKeyboardLayout(coveredHeight: coveredHeight, snapshot: snapshot)
        }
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

    static func bannerArea(in layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> CGRect {
        let picture = layout.videoFrame
        let sides = snapshot.coveredSides(of: picture)
        let top = layout.pose == .full ? max(0, max(snapshot.safeArea.top, 8) - picture.minY) : 0
        return CGRect(
            x: picture.minX + sides.leading,
            y: picture.minY + top,
            width: picture.width - sides.leading - sides.trailing,
            height: max(0, picture.height - top)
        )
    }

    static func guideCardInsets(
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        hasSwapButton: Bool
    ) -> EdgeInsets {
        var insets = layout.trackpadFrame.map(snapshot.coveredSides) ?? EdgeInsets()
        guard layout.keyboard?.arrangement == .halves || hasSwapButton else {
            return insets
        }
        let room = toolButtonSize + toolButtonInset
        insets.leading += snapshot.isLeftHanded ? room : 0
        insets.trailing += snapshot.isLeftHanded ? 0 : room
        return insets
    }

    static func toolButtonCenter(for layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> CGPoint {
        let reach = toolButtonSize / 2 + toolButtonInset
        let size = snapshot.containerSize
        let lowest = size.height - snapshot.safeArea.bottom - reach
        let hasHalves = layout.keyboard?.arrangement == .halves
        if layout.pose != .full, let trackpad = layout.trackpadFrame {
            return CGPoint(
                x: snapshot.isLeftHanded
                    ? max(trackpad.minX, snapshot.safeArea.leading) + reach
                    : min(trackpad.maxX, size.width - snapshot.safeArea.trailing) - reach,
                y: hasHalves ? trackpad.minY + reach : min(trackpad.maxY - reach, lowest)
            )
        }
        if hasHalves {
            return CGPoint(x: size.width / 2, y: lowest)
        }
        let keysTop = layout.shortcutBarFrame?.minY ?? layout.keyboard?.frame.minY ?? layout.videoFrame.maxY
        let left = max(layout.videoFrame.minX, snapshot.safeArea.leading) + reach
        let right = min(layout.videoFrame.maxX, size.width - snapshot.safeArea.trailing) - reach
        return CGPoint(
            x: snapshot.isLeftHanded ? left : right,
            y: min(layout.videoFrame.maxY - reach, keysTop - reach, lowest)
        )
    }

    static func fanFits(above button: CGPoint, snapshot: FoldGeometrySnapshot) -> Bool {
        button.y - snapshot.safeArea.top >= ToolFanGeometry.reach
    }

    static func toolListFrame(for button: CGPoint, snapshot: FoldGeometrySnapshot) -> CGRect {
        let radius = toolButtonSize / 2
        let isLeftHanded = snapshot.isLeftHanded
        let edge = isLeftHanded
            ? snapshot.containerSize.width - snapshot.safeArea.trailing - toolButtonInset
            : snapshot.safeArea.leading + toolButtonInset
        let top = snapshot.safeArea.top + toolListGap
        let heightAbove = button.y - radius - toolListGap - top
        guard heightAbove < shortestToolList else {
            let near = isLeftHanded ? button.x - radius : button.x + radius
            return CGRect(x: min(near, edge), y: top, width: abs(near - edge), height: heightAbove)
        }
        let near = isLeftHanded ? button.x + radius + toolListGap : button.x - radius - toolListGap
        return CGRect(
            x: min(near, edge),
            y: top,
            width: abs(near - edge),
            height: snapshot.containerSize.height - toolListGap - top
                - max(snapshot.safeArea.bottom, snapshot.phoneKeyboardHeight ?? 0)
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

    static func belowTopInset(_ snapshot: FoldGeometrySnapshot) -> CGRect {
        let top = min(snapshot.safeArea.top, snapshot.containerSize.height / 2)
        return CGRect(
            x: 0,
            y: top,
            width: snapshot.containerSize.width,
            height: snapshot.containerSize.height - top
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

extension FoldGeometrySnapshot {
    func coveredSides(of frame: CGRect) -> EdgeInsets {
        EdgeInsets(
            top: 0,
            leading: max(0, safeArea.leading - frame.minX),
            bottom: 0,
            trailing: max(0, frame.maxX - containerSize.width + safeArea.trailing)
        )
    }
}
