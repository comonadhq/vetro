import CoreGraphics
import CoreProtocol
import Foundation

enum MacTextSize: String, CaseIterable, Identifiable, Sendable {
    case large
    case standard
    case moreSpace

    var id: Self {
        self
    }

    fileprivate var step: CGFloat {
        switch self {
        case .large: 0.8
        case .standard: 1
        case .moreSpace: 1.25
        }
    }
}

struct DisplayFit: Equatable, Sendable {
    private static let phoneScale: CGFloat = 1.6

    let region: CGSize
    let isPad: Bool

    func request(for size: MacTextSize) -> VirtualDisplayRequest? {
        let (short, long) = (min(region.width, region.height), max(region.width, region.height))
        guard short > 0 else {
            return nil
        }
        let smallest = MacTextSize.large.step
        let scale = max(
            isPad ? 1 : Self.phoneScale,
            RetinaDisplayMode.minShortSide / (short * smallest),
            RetinaDisplayMode.minLongSide / (long * smallest)
        ) * size.step
        let viewport = try? ViewportPixels(
            width: UInt32(clamping: Int((region.width * scale * 2).rounded())),
            height: UInt32(clamping: Int((region.height * scale * 2).rounded()))
        )
        return viewport.map { VirtualDisplayRequest(viewport: $0, aspect: .viewport) }
    }
}

extension FoldGeometryAdapter {
    private static let splitDisplayAspect: CGFloat = 4.0 / 3.0

    static func displayFit(for snapshot: FoldGeometrySnapshot) -> DisplayFit {
        var fixed = snapshot
        fixed.pictureAspect = splitDisplayAspect
        let layout = computeLayout(for: fixed)
        guard layout.pose == .full else {
            return DisplayFit(region: layout.videoFrame.size, isPad: snapshot.isPad)
        }
        return DisplayFit(region: fullRegion(for: snapshot), isPad: snapshot.isPad)
    }

    private static func fullRegion(for snapshot: FoldGeometrySnapshot) -> CGSize {
        let (screen, safeArea) = (snapshot.containerSize, snapshot.safeArea)
        guard !snapshot.isPad else {
            return screen
        }
        guard screen.width > screen.height else {
            return CGSize(width: screen.width, height: screen.height - 2 * max(safeArea.top, safeArea.bottom))
        }
        return CGSize(width: screen.width - 2 * max(safeArea.leading, safeArea.trailing), height: screen.height)
    }
}
