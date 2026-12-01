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
}

struct FoldGeometrySnapshot: Equatable, Sendable {
    let containerSize: CGSize
    let hingePosture: DeviceHingePosture
    let hingeAngleDegrees: Double?
    let divisionRegion: FoldDivisionRegion?
    let isCompactWidth: Bool

    init(
        containerSize: CGSize,
        hingePosture: DeviceHingePosture,
        hingeAngleDegrees: Double?,
        divisionRegion: FoldDivisionRegion?,
        isCompactWidth: Bool
    ) {
        self.containerSize = containerSize
        self.hingePosture = hingePosture
        self.hingeAngleDegrees = hingeAngleDegrees
        self.divisionRegion = divisionRegion
        self.isCompactWidth = isCompactWidth
    }

    init(
        containerSize: CGSize,
        observation: FoldObservation,
        horizontalSizeClass: UserInterfaceSizeClass?
    ) {
        self.containerSize = containerSize
        hingePosture = observation.hingePosture
        hingeAngleDegrees = observation.hingeAngleDegrees
        divisionRegion = observation.divisionRegion
        isCompactWidth = horizontalSizeClass == .compact || containerSize.width <= 375
    }
}

enum WorkspacePose: Equatable, Sendable {
    case standard
    case tabletop(creaseFrame: CGRect)
    case compact
    case vertical(creaseFrame: CGRect)

    var isCompactControls: Bool {
        switch self {
        case .compact, .tabletop, .vertical:
            true
        case .standard:
            false
        }
    }
}

struct WorkspaceLayoutRects: Equatable, Sendable {
    let pose: WorkspacePose
    let utilityStripFrame: CGRect
    let videoFrame: CGRect
    let controlsFrame: CGRect
    let creaseFrame: CGRect?

    var hasZeroOverlap: Bool {
        let contentRects = [utilityStripFrame, videoFrame, controlsFrame]
        for index in contentRects.indices {
            let current = contentRects[index]
            guard current.width > 0, current.height > 0 else {
                return false
            }
            for otherIndex in contentRects.indices where otherIndex > index {
                if current.intersects(contentRects[otherIndex]) {
                    return false
                }
            }
            if let creaseFrame, current.intersects(creaseFrame) {
                return false
            }
        }
        return true
    }

    func fitsInside(_ containerSize: CGSize) -> Bool {
        let bounds = CGRect(origin: .zero, size: containerSize).insetBy(dx: -0.5, dy: -0.5)
        return [utilityStripFrame, videoFrame, controlsFrame].allSatisfy { rect in
            rect.width > 0 && rect.height > 0 && bounds.contains(rect)
        }
    }
}

enum FoldGeometryAdapter {
    private struct StackedLayoutMetrics {
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        let spacing: CGFloat
        let stripHeight: CGFloat
    }

    private static let standardMetrics = StackedLayoutMetrics(
        horizontalPadding: 10,
        verticalPadding: 6,
        spacing: 8,
        stripHeight: 40
    )

    private static let compactMetrics = StackedLayoutMetrics(
        horizontalPadding: 6,
        verticalPadding: 4,
        spacing: 6,
        stripHeight: 34
    )

    private static let creaseClearance: CGFloat = 6
    private static let minimumTabletopUpperHeight: CGFloat = 90
    private static let minimumTabletopLowerHeight: CGFloat = 130
    private static let minimumVerticalPaneWidth: CGFloat = 170

    static func resolvePose(from snapshot: FoldGeometrySnapshot) -> WorkspacePose {
        if let active = activeClippedCrease(from: snapshot) {
            switch active.orientation {
            case .horizontal:
                if isTabletopPosture(snapshot),
                   canFitTabletop(crease: active.frame, in: snapshot.containerSize) {
                    return .tabletop(creaseFrame: active.frame)
                }
            case .vertical:
                if isVerticalSplitPosture(snapshot),
                   canFitVertical(crease: active.frame, in: snapshot.containerSize) {
                    return .vertical(creaseFrame: active.frame)
                }
            }
        }

        if snapshot.hingePosture == .closed || (snapshot.isCompactWidth && snapshot.containerSize.width < 360) {
            return .compact
        }
        return .standard
    }

    static func computeLayout(for snapshot: FoldGeometrySnapshot) -> WorkspaceLayoutRects {
        let pose = resolvePose(from: snapshot)
        switch pose {
        case .standard:
            return computeStackedFallback(
                pose: .standard,
                snapshot: snapshot,
                defaultMetrics: standardMetrics
            )
        case .compact:
            return computeStackedFallback(
                pose: .compact,
                snapshot: snapshot,
                defaultMetrics: compactMetrics
            )
        case let .tabletop(creaseFrame):
            return computeTabletopLayout(creaseFrame: creaseFrame, size: snapshot.containerSize)
        case let .vertical(creaseFrame):
            return computeVerticalLayout(creaseFrame: creaseFrame, size: snapshot.containerSize)
        }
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

    private static func isTabletopPosture(_ snapshot: FoldGeometrySnapshot) -> Bool {
        if snapshot.hingePosture == .partiallyOpen {
            return true
        }
        if let angle = snapshot.hingeAngleDegrees {
            return (45.0 ... 155.0).contains(angle)
        }
        return false
    }

    private static func isVerticalSplitPosture(_ snapshot: FoldGeometrySnapshot) -> Bool {
        snapshot.hingePosture == .partiallyOpen || snapshot.hingePosture == .fullyOpen
    }

    private static func canFitTabletop(crease: CGRect, in size: CGSize) -> Bool {
        let upperAvailable = crease.minY - compactMetrics.verticalPadding - creaseClearance
        let lowerAvailable = size.height - crease.maxY - compactMetrics.verticalPadding - creaseClearance
        return upperAvailable >= minimumTabletopUpperHeight
            && lowerAvailable >= minimumTabletopLowerHeight
            && size.width >= 240
    }

    private static func canFitVertical(crease: CGRect, in size: CGSize) -> Bool {
        let leadingAvailable = crease.minX - compactMetrics.horizontalPadding - creaseClearance
        let trailingAvailable = size.width - crease.maxX - compactMetrics.horizontalPadding - creaseClearance
        return leadingAvailable >= minimumVerticalPaneWidth
            && trailingAvailable >= minimumVerticalPaneWidth
            && size.height >= 240
    }

    private static func activeClippedCrease(from snapshot: FoldGeometrySnapshot) -> FoldDivisionRegion? {
        let bounds = CGRect(origin: .zero, size: snapshot.containerSize)
        guard let division = snapshot.divisionRegion,
              division.isActive,
              !division.frame.isEmpty
        else {
            return nil
        }
        let clipped = division.frame.intersection(bounds)
        guard !clipped.isNull, !clipped.isEmpty else {
            return nil
        }
        return FoldDivisionRegion(frame: clipped, isActive: true)
    }

    private static func computeStackedFallback(
        pose: WorkspacePose,
        snapshot: FoldGeometrySnapshot,
        defaultMetrics: StackedLayoutMetrics
    ) -> WorkspaceLayoutRects {
        let fullBounds = CGRect(origin: .zero, size: snapshot.containerSize)
        if let active = activeClippedCrease(from: snapshot) {
            let safeRegion = largestCreaseFreeRegion(for: active, in: snapshot.containerSize)
            if safeRegion.width > 0, safeRegion.height > 0 {
                return computeStackedLayout(
                    pose: pose,
                    bounds: safeRegion,
                    metrics: compactMetrics,
                    creaseFrame: active.frame
                )
            }
            return WorkspaceLayoutRects(
                pose: pose,
                utilityStripFrame: .zero,
                videoFrame: .zero,
                controlsFrame: .zero,
                creaseFrame: active.frame
            )
        }
        return computeStackedLayout(
            pose: pose,
            bounds: fullBounds,
            metrics: defaultMetrics,
            creaseFrame: nil
        )
    }

    private static func largestCreaseFreeRegion(for crease: FoldDivisionRegion, in size: CGSize) -> CGRect {
        let padded = creaseFreeRegion(for: crease, in: size, clearance: creaseClearance)
        if padded.width > 0, padded.height > 0 {
            return padded
        }
        return creaseFreeRegion(for: crease, in: size, clearance: 0)
    }

    private static func creaseFreeRegion(
        for crease: FoldDivisionRegion,
        in size: CGSize,
        clearance: CGFloat
    ) -> CGRect {
        switch crease.orientation {
        case .vertical:
            let leadingWidth = max(0, clearance > 0 ? floor(crease.frame.minX - clearance) : crease.frame.minX)
            let trailingX = clearance > 0 ? ceil(crease.frame.maxX + clearance) : crease.frame.maxX
            let trailingWidth = max(0, size.width - trailingX)
            if leadingWidth >= trailingWidth {
                return CGRect(x: 0, y: 0, width: leadingWidth, height: size.height)
            }
            return CGRect(x: trailingX, y: 0, width: trailingWidth, height: size.height)
        case .horizontal:
            let upperHeight = max(0, clearance > 0 ? floor(crease.frame.minY - clearance) : crease.frame.minY)
            let lowerY = clearance > 0 ? ceil(crease.frame.maxY + clearance) : crease.frame.maxY
            let lowerHeight = max(0, size.height - lowerY)
            if upperHeight >= lowerHeight {
                return CGRect(x: 0, y: 0, width: size.width, height: upperHeight)
            }
            return CGRect(x: 0, y: lowerY, width: size.width, height: lowerHeight)
        }
    }

    private static func computeStackedLayout(
        pose: WorkspacePose,
        bounds: CGRect,
        metrics: StackedLayoutMetrics,
        creaseFrame: CGRect?
    ) -> WorkspaceLayoutRects {
        let padX = min(metrics.horizontalPadding, floor(max(0, bounds.width - 1) / 2))
        let contentX = bounds.minX + padX
        let contentWidth = max(0, bounds.width - padX * 2)

        if bounds.height < 3 {
            let slice = bounds.height / 3
            return WorkspaceLayoutRects(
                pose: pose,
                utilityStripFrame: CGRect(x: contentX, y: bounds.minY, width: contentWidth, height: slice),
                videoFrame: CGRect(x: contentX, y: bounds.minY + slice, width: contentWidth, height: slice),
                controlsFrame: CGRect(x: contentX, y: bounds.minY + slice * 2, width: contentWidth, height: slice),
                creaseFrame: creaseFrame
            )
        }

        let padY = min(metrics.verticalPadding, floor(max(0, bounds.height - 3) / 4))
        let innerHeight = bounds.height - padY * 2
        let spacing = min(metrics.spacing, floor(max(0, innerHeight - 3) / 4))
        let effectiveStripHeight = min(metrics.stripHeight, max(1, floor(innerHeight * 0.2)))
        let remainingHeight = max(2, innerHeight - effectiveStripHeight - spacing * 2)
        let videoHeight = max(1, floor(remainingHeight * 0.5))
        let controlsHeight = max(1, remainingHeight - videoHeight)

        let stripY = bounds.minY + padY
        let videoY = stripY + effectiveStripHeight + spacing
        let controlsY = videoY + videoHeight + spacing

        return WorkspaceLayoutRects(
            pose: pose,
            utilityStripFrame: CGRect(
                x: contentX,
                y: stripY,
                width: contentWidth,
                height: effectiveStripHeight
            ),
            videoFrame: CGRect(
                x: contentX,
                y: videoY,
                width: contentWidth,
                height: videoHeight
            ),
            controlsFrame: CGRect(
                x: contentX,
                y: controlsY,
                width: contentWidth,
                height: controlsHeight
            ),
            creaseFrame: creaseFrame
        )
    }

    private static func computeTabletopLayout(creaseFrame: CGRect, size: CGSize) -> WorkspaceLayoutRects {
        let paddingX = compactMetrics.horizontalPadding
        let paddingY = compactMetrics.verticalPadding
        let contentWidth = max(1, size.width - paddingX * 2)

        let videoTop = paddingY
        let videoHeight = max(1, floor(creaseFrame.minY - creaseClearance - videoTop))

        let lowerTop = ceil(creaseFrame.maxY + creaseClearance)
        let lowerHeight = max(2, size.height - paddingY - lowerTop)
        let stripHeight = min(compactMetrics.stripHeight, max(1, floor(lowerHeight * 0.25)))
        let controlsTop = lowerTop + stripHeight + compactMetrics.spacing
        let controlsHeight = max(1, size.height - paddingY - controlsTop)

        return WorkspaceLayoutRects(
            pose: .tabletop(creaseFrame: creaseFrame),
            utilityStripFrame: CGRect(x: paddingX, y: lowerTop, width: contentWidth, height: stripHeight),
            videoFrame: CGRect(x: paddingX, y: videoTop, width: contentWidth, height: videoHeight),
            controlsFrame: CGRect(x: paddingX, y: controlsTop, width: contentWidth, height: controlsHeight),
            creaseFrame: creaseFrame
        )
    }

    private static func computeVerticalLayout(creaseFrame: CGRect, size: CGSize) -> WorkspaceLayoutRects {
        let paddingX = compactMetrics.horizontalPadding
        let paddingY = compactMetrics.verticalPadding
        let contentHeight = max(2, size.height - paddingY * 2)

        let videoX = paddingX
        let videoWidth = max(1, floor(creaseFrame.minX - creaseClearance - videoX))

        let trailingX = ceil(creaseFrame.maxX + creaseClearance)
        let trailingWidth = max(1, size.width - paddingX - trailingX)
        let stripHeight = min(compactMetrics.stripHeight, max(1, floor(contentHeight * 0.2)))
        let controlsTop = paddingY + stripHeight + compactMetrics.spacing
        let controlsHeight = max(1, size.height - paddingY - controlsTop)

        return WorkspaceLayoutRects(
            pose: .vertical(creaseFrame: creaseFrame),
            utilityStripFrame: CGRect(x: trailingX, y: paddingY, width: trailingWidth, height: stripHeight),
            videoFrame: CGRect(x: videoX, y: paddingY, width: videoWidth, height: contentHeight),
            controlsFrame: CGRect(x: trailingX, y: controlsTop, width: trailingWidth, height: controlsHeight),
            creaseFrame: creaseFrame
        )
    }
}

struct WorkspaceMeasuredFrames: Equatable, Sendable {
    var utilityStripFrame: CGRect = .zero
    var videoFrame: CGRect = .zero
    var controlsFrame: CGRect = .zero
}

struct WorkspaceRegionFramesKey: PreferenceKey {
    static let defaultValue = WorkspaceMeasuredFrames()

    static func reduce(value: inout WorkspaceMeasuredFrames, nextValue: () -> WorkspaceMeasuredFrames) {
        let next = nextValue()
        if !next.utilityStripFrame.isEmpty {
            value.utilityStripFrame = next.utilityStripFrame
        }
        if !next.videoFrame.isEmpty {
            value.videoFrame = next.videoFrame
        }
        if !next.controlsFrame.isEmpty {
            value.controlsFrame = next.controlsFrame
        }
    }
}

struct HingeStateObserverModifier: ViewModifier {
    let onChange: @MainActor @Sendable (DeviceHingePosture, Double?) -> Void

    func body(content: Content) -> some View {
        #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                content.onHingeChange { _, newContext in
                    let posture: DeviceHingePosture
                    let angleDegrees: Double?
                    if let hinge = newContext.hinge {
                        switch hinge.status {
                        case .closed:
                            posture = .closed
                        case .partiallyOpen:
                            posture = .partiallyOpen
                        case .fullyOpen:
                            posture = .fullyOpen
                        default:
                            posture = .unavailable
                        }
                        angleDegrees = hinge.angle.degrees
                    } else {
                        posture = .unavailable
                        angleDegrees = nil
                    }
                    let callback = onChange
                    Task { @MainActor in
                        callback(posture, angleDegrees)
                    }
                }
            } else {
                content
            }
        #else
            content
        #endif
    }
}
