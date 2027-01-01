import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
@testable import VetroClient

@Suite("The Mac display takes the shape of the device")
struct DisplayFitTests {
    private static let phones = [
        DeviceScreen(short: 402, long: 874, corner: 62),
        DeviceScreen(short: 440, long: 956, corner: 62),
        DeviceScreen(short: 420, long: 912, corner: 68),
        DeviceScreen(short: 393, long: 852, corner: 59),
        DeviceScreen(short: 390, long: 844, corner: 47)
    ]
    private static let pads = [
        DeviceScreen(short: 834, long: 1210),
        DeviceScreen(short: 1032, long: 1376),
        DeviceScreen(short: 744, long: 1133)
    ]

    @Test(
        "An iPhone in landscape gets three sizes, and Large shows the text at 10 points [control:device-display-text]"
    )
    func phoneTextSizes() throws {
        let fit = FoldGeometryAdapter.displayFit(for: Self.phones[0].snapshot(isWide: true, view: .full))
        let sizes = try MacTextSize.allCases.map { try Self.macPoints(of: fit, at: $0) }
        #expect(sizes == [
            CGSize(width: 960, height: 514),
            CGSize(width: 1200, height: 644),
            CGSize(width: 1500, height: 804)
        ])
        for phone in Self.phones {
            let fit = FoldGeometryAdapter.displayFit(for: phone.snapshot(isWide: true, view: .full))
            let shown = try 13 * fit.region.width / Self.macPoints(of: fit, at: .large).width
            #expect(shown >= 10, "\(phone)")
        }
    }

    @Test("An iPad shows one Mac point on each point at Standard [control:device-display-pad]")
    func padStandardIsOneToOne() throws {
        let fit = FoldGeometryAdapter.displayFit(for: Self.pads[0].snapshot(isWide: true, view: .full))
        #expect(try Self.macPoints(of: fit, at: .standard) == CGSize(width: 1210, height: 834))
        #expect(try Self.macPoints(of: fit, at: .moreSpace) == CGSize(width: 1512, height: 1042))
    }

    @Test("Each size fills the region in each direction and view, and the sizes differ [control:device-display-fill]")
    func eachSizeFillsTheRegion() throws {
        for screen in Self.phones + Self.pads {
            for (isWide, view) in [(true, ScreenView.full), (true, .split), (false, .full), (false, .split)] {
                let fit = FoldGeometryAdapter.displayFit(for: screen.snapshot(isWide: isWide, view: view))
                let sizes = try MacTextSize.allCases.map { try Self.macPoints(of: fit, at: $0) }
                for size in sizes {
                    let shown = PredictedCursorState.fittedVideoRect(videoSize: size, in: fit.region)
                    #expect(shown == CGRect(origin: .zero, size: fit.region), "\(screen) \(isWide) \(view) \(size)")
                }
                #expect(sizes[0].width < sizes[1].width && sizes[1].width < sizes[2].width, "\(screen) \(sizes)")
            }
        }
    }

    @Test("The Vetro Display gives the Mac nearly the whole screen in Full [control:device-display-share]")
    func vetroDisplayUsesTheScreen() throws {
        for pad in Self.pads {
            for isWide in [true, false] {
                #expect(try Self.share(on: pad, isWide: isWide) >= 0.95, "\(pad) \(isWide)")
            }
        }
        for phone in Self.phones {
            #expect(try Self.share(on: phone, isWide: true) >= 0.8, "\(phone)")
        }
    }

    private static func share(on screen: DeviceScreen, isWide: Bool) throws -> CGFloat {
        let snapshot = screen.snapshot(isWide: isWide, view: .full)
        let mac = try macPoints(of: FoldGeometryAdapter.displayFit(for: snapshot), at: .standard)
        let picture = PredictedCursorState.fittedVideoRect(videoSize: mac, in: snapshot.containerSize)
        return picture.width * picture.height / (snapshot.containerSize.width * snapshot.containerSize.height)
    }

    @Test("A narrow iPad window keeps three sizes or offers none [control:device-display-narrow]", arguments: [
        NarrowWindow(width: 417, height: 1210, offersSizes: true),
        NarrowWindow(width: 516, height: 1376, offersSizes: true),
        NarrowWindow(width: 375, height: 1376, offersSizes: false)
    ])
    func narrowWindowKeepsThreeSizes(window: NarrowWindow) throws {
        let fit = DisplayFit(region: CGSize(width: window.width, height: window.height), isPad: true)
        #expect(fit.offersTextSizes == window.offersSizes)
        let widths = try MacTextSize.allCases.map { try Self.macPoints(of: fit, at: $0).width }
        #expect((widths[0] < widths[1] && widths[1] < widths[2]) == window.offersSizes, "\(widths)")
    }

    @Test("A foldable keeps the corners clear, open and closed [control:device-display-fold]")
    func foldableKeepsTheCornersClear() {
        let open = FoldGeometrySnapshot(
            containerSize: CGSize(width: 951, height: 669),
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
            view: .full
        )
        let closed = FoldGeometrySnapshot(
            containerSize: CGSize(width: 466, height: 678),
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            view: .full
        )
        #expect(FoldGeometryAdapter.displayFit(for: open).region == CGSize(width: 883, height: 669))
        #expect(FoldGeometryAdapter.displayFit(for: closed).region == CGSize(width: 466, height: 610))
    }

    @Test("The picture stays clear of the round corners of an iPhone [control:device-display-corners]")
    func pictureStaysClearOfCorners() throws {
        for phone in Self.phones {
            for isWide in [true, false] {
                let snapshot = phone.snapshot(isWide: isWide, view: .full)
                let size = try Self.macPoints(of: FoldGeometryAdapter.displayFit(for: snapshot), at: .large)
                let shown = PredictedCursorState.fittedVideoRect(videoSize: size, in: snapshot.containerSize)
                let clear = isWide ? shown.minX : shown.minY
                #expect(abs(clear - phone.corner) <= 2, "\(phone) \(shown)")
            }
        }
    }

    @Test("The picture on the screen does not change the next request [control:device-display-no-loop]")
    func pictureDoesNotChangeTheRequest() {
        var snapshot = Self.phones[0].snapshot(isWide: false, view: .split)
        for aspect in [16.0 / 10.0, 4.0 / 3.0, 2.17, 0.46] {
            snapshot.pictureAspect = aspect
            let fit = FoldGeometryAdapter.displayFit(for: snapshot)
            #expect(fit == DisplayFit(region: CGSize(width: 402, height: 301), isPad: false))
        }
    }

    @Test("The phone keyboard of a Session does not change the next request", arguments: [ScreenView.full, .split])
    func phoneKeyboardDoesNotChangeTheRequest(view: ScreenView) {
        for screen in Self.phones + Self.pads {
            for isWide in [true, false] {
                var snapshot = screen.snapshot(isWide: isWide, view: view)
                let fit = FoldGeometryAdapter.displayFit(for: snapshot)
                snapshot.isKeyboardShown = false
                for height: CGFloat? in [nil, 0, 55, 336] {
                    snapshot.phoneKeyboardHeight = height
                    #expect(FoldGeometryAdapter.displayFit(for: snapshot) == fit, "\(screen) \(isWide) \(height ?? -1)")
                }
            }
        }
    }

    @Test("A zoom of the picture never changes the Mac display or the pose [control:device-display-no-zoom]")
    func zoomDoesNotChangeTheRequest() {
        for screen in Self.phones + Self.pads {
            for (isWide, view) in [(true, ScreenView.full), (true, .split), (false, .full), (false, .split)] {
                for keys in Self.keys {
                    var snapshot = screen.snapshot(isWide: isWide, view: view).showing(keys)
                    snapshot.showsShortcutBar = true
                    let fit = FoldGeometryAdapter.displayFit(for: snapshot)
                    let pose = FoldGeometryAdapter.resolvePose(from: snapshot)
                    for zoom in stride(from: CGFloat(1), through: 8, by: 0.5) {
                        snapshot.zoom = zoom
                        let name = "\(screen) \(isWide) \(view) \(keys) \(zoom)"
                        #expect(FoldGeometryAdapter.displayFit(for: snapshot) == fit, "\(name)")
                        #expect(FoldGeometryAdapter.resolvePose(from: snapshot) == pose, "\(name)")
                    }
                }
            }
        }
    }

    @Test("In Full, each keyboard asks for the display of the whole screen [control:device-display-full-keyboard]")
    func fullKeepsItsDisplayWithKeys() {
        for screen in Self.phones + Self.pads {
            for isWide in [true, false] {
                for hasBar in [false, true] {
                    var snapshot = screen.snapshot(isWide: isWide, view: .full)
                    snapshot.showsShortcutBar = hasBar
                    let width = snapshot.containerSize.width - (isWide ? 2 * screen.corner : 0)
                    let height = snapshot.containerSize.height - (isWide ? 0 : 2 * screen.corner)
                    for keys in Self.keys {
                        for aspect in [1.6, 4.0 / 3.0, 0.54] as [CGFloat] {
                            var shown = snapshot.showing(keys)
                            shown.pictureAspect = aspect
                            #expect(
                                FoldGeometryAdapter.displayFit(for: shown).region
                                    == CGSize(width: width, height: height),
                                "\(screen) \(isWide) \(keys) \(aspect)"
                            )
                        }
                    }
                }
            }
        }
    }

    private static let keys: [Keys] = [.none, .mac, .device(300)]

    @Test("A picture fills a rest of 0.5 percent and keeps a larger rest [control:device-display-rest]")
    func smallRestIsFilled() {
        let screen = CGSize(width: 1000, height: 1000)
        let near = PredictedCursorState.fittedVideoRect(videoSize: CGSize(width: 1000, height: 996), in: screen)
        let far = PredictedCursorState.fittedVideoRect(videoSize: CGSize(width: 1000, height: 990), in: screen)
        #expect(near == CGRect(x: 0, y: 0, width: 1000, height: 1000))
        #expect(far == CGRect(x: 0, y: 5, width: 1000, height: 990))
    }

    private static func macPoints(of fit: DisplayFit, at size: MacTextSize) throws -> CGSize {
        let mode = try RetinaDisplayMode.resolve(#require(fit.request(for: size)))
        return CGSize(width: Int(mode.pointWidth), height: Int(mode.pointHeight))
    }
}

struct NarrowWindow {
    let width: CGFloat
    let height: CGFloat
    let offersSizes: Bool
}

private enum Keys {
    case none
    case mac
    case device(CGFloat)
}

private extension FoldGeometrySnapshot {
    func showing(_ keys: Keys) -> Self {
        var next = self
        switch keys {
        case .none: (next.isKeyboardShown, next.phoneKeyboardHeight) = (false, nil)
        case .mac: (next.isKeyboardShown, next.phoneKeyboardHeight) = (true, nil)
        case let .device(height): (next.isKeyboardShown, next.phoneKeyboardHeight) = (false, height)
        }
        return next
    }
}

private struct DeviceScreen {
    let short: CGFloat
    let long: CGFloat
    var corner: CGFloat = 0

    func snapshot(isWide: Bool, view: ScreenView) -> FoldGeometrySnapshot {
        let isPad = corner == 0
        let phoneInsets = isWide
            ? EdgeInsets(top: 0, leading: corner, bottom: 21, trailing: corner)
            : EdgeInsets(top: corner, leading: 0, bottom: 34, trailing: 0)
        return FoldGeometrySnapshot(
            containerSize: isWide ? CGSize(width: long, height: short) : CGSize(width: short, height: long),
            safeArea: isPad ? EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0) : phoneInsets,
            view: view,
            isPad: isPad
        )
    }
}
