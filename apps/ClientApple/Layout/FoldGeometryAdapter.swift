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
        let bounds = CGRect(origin: .zero, size: snapshot.containerSize)
        if let division = snapshot.divisionRegion,
           division.isActive,
           !division.frame.isEmpty {
            let clippedCrease = division.frame.intersection(bounds)
            if !clippedCrease.isNull, !clippedCrease.isEmpty {
                switch division.orientation {
                case .horizontal:
                    if isTabletopPosture(snapshot),
                       canFitTabletop(crease: clippedCrease, in: snapshot.containerSize) {
                        return .tabletop(creaseFrame: clippedCrease)
                    }
                case .vertical:
                    if isVerticalSplitPosture(snapshot),
                       canFitVertical(crease: clippedCrease, in: snapshot.containerSize) {
                        return .vertical(creaseFrame: clippedCrease)
                    }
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
            return computeStackedLayout(
                pose: .standard,
                size: snapshot.containerSize,
                metrics: standardMetrics
            )
        case .compact:
            return computeStackedLayout(
                pose: .compact,
                size: snapshot.containerSize,
                metrics: compactMetrics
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

    private static func computeStackedLayout(
        pose: WorkspacePose,
        size: CGSize,
        metrics: StackedLayoutMetrics
    ) -> WorkspaceLayoutRects {
        let contentWidth = max(1, size.width - metrics.horizontalPadding * 2)
        let effectiveStripHeight = min(metrics.stripHeight, max(1, (size.height - metrics.verticalPadding * 2) * 0.2))
        let remainingHeight = max(
            2,
            size.height - metrics.verticalPadding * 2 - effectiveStripHeight - metrics.spacing * 2
        )
        let videoHeight = floor(remainingHeight * 0.5)
        let controlsHeight = max(1, remainingHeight - videoHeight)

        let stripY = metrics.verticalPadding
        let videoY = stripY + effectiveStripHeight + metrics.spacing
        let controlsY = videoY + videoHeight + metrics.spacing

        return WorkspaceLayoutRects(
            pose: pose,
            utilityStripFrame: CGRect(
                x: metrics.horizontalPadding,
                y: stripY,
                width: contentWidth,
                height: effectiveStripHeight
            ),
            videoFrame: CGRect(
                x: metrics.horizontalPadding,
                y: videoY,
                width: contentWidth,
                height: videoHeight
            ),
            controlsFrame: CGRect(
                x: metrics.horizontalPadding,
                y: controlsY,
                width: contentWidth,
                height: controlsHeight
            ),
            creaseFrame: nil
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
