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
}

struct DisplayFit: Equatable, Sendable {
    private static let phoneScale: CGFloat = 1.6
    private static let largeStep: CGFloat = 0.8
    private static let widestRange: CGFloat = 1.25 / largeStep
    private static let smallestUsefulRange: CGFloat = 1.05

    let region: CGSize
    let isPad: Bool

    var offersTextSizes: Bool {
        scaleRange.map { $0.upperBound >= $0.lowerBound * Self.smallestUsefulRange } ?? false
    }

    func request(for size: MacTextSize) -> VirtualDisplayRequest? {
        guard let scales = scaleRange else {
            return nil
        }
        let scale = switch size {
        case .large: scales.lowerBound
        case .standard: (scales.lowerBound * scales.upperBound).squareRoot()
        case .moreSpace: scales.upperBound
        }
        let viewport = try? ViewportPixels(
            width: UInt32(clamping: Int((region.width * scale * 2).rounded())),
            height: UInt32(clamping: Int((region.height * scale * 2).rounded()))
        )
        return viewport.map { VirtualDisplayRequest(viewport: $0, aspect: .viewport) }
    }

    private var scaleRange: ClosedRange<CGFloat>? {
        let (short, long) = (min(region.width, region.height), max(region.width, region.height))
        guard short > 0 else {
            return nil
        }
        let smallest = max(RetinaDisplayMode.minShortSide / short, RetinaDisplayMode.minLongSide / long)
        let largest = min(
            CGFloat(RetinaDisplayMode.maxPixelWidth) / 2 / region.width,
            CGFloat(RetinaDisplayMode.maxPixelHeight) / 2 / region.height
        )
        let wanted = max(Self.largeStep * (isPad ? 1 : Self.phoneScale), smallest)
        let upper = min(wanted * Self.widestRange, largest)
        let lower = max(min(wanted, upper / Self.widestRange), smallest)
        return lower ... max(lower, upper)
    }
}

extension FoldGeometryAdapter {
    private static let splitDisplayAspect: CGFloat = 4.0 / 3.0

    static func displayFit(for snapshot: FoldGeometrySnapshot) -> DisplayFit {
        var fixed = snapshot
        fixed.pictureAspect = splitDisplayAspect
        fixed.isKeyboardShown = true
        fixed.phoneKeyboardHeight = nil
        fixed.zoom = 1
        guard resolvePose(from: fixed) != .full else {
            return DisplayFit(region: fullRegion(for: snapshot), isPad: snapshot.isPad)
        }
        return DisplayFit(region: computeLayout(for: fixed).videoFrame.size, isPad: snapshot.isPad)
    }

    private static func fullRegion(for snapshot: FoldGeometrySnapshot) -> CGSize {
        let (screen, safeArea) = (snapshot.containerSize, snapshot.safeArea)
        guard !snapshot.isPad else {
            return screen
        }
        let clear = safeArea.bottom
        return screen.width > screen.height
            ? CGSize(width: screen.width - 2 * max(safeArea.leading, safeArea.trailing, clear), height: screen.height)
            : CGSize(width: screen.width, height: screen.height - 2 * max(safeArea.top, clear))
    }
}
