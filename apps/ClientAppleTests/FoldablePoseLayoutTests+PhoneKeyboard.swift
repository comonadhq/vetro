import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

extension FoldablePoseLayoutTests {
    private static let phoneInsets = EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)

    @Test("The phone keyboard keeps the picture and the trackpad of the Mac keys [control:phone-keyboard-split-place]")
    func phoneKeyboardKeepsThePicture() throws {
        for aspect in [1.6, 4.0 / 3.0] as [CGFloat] {
            let mac = FoldGeometrySnapshot(
                containerSize: CGSize(width: 402, height: 874),
                safeArea: Self.phoneInsets,
                pictureAspect: aspect
            )
            var phone = mac
            phone.isKeyboardShown = false
            phone.phoneKeyboardHeight = 335
            let layout = FoldGeometryAdapter.computeLayout(for: phone)
            let trackpad = try #require(layout.trackpadFrame)
            let keyboard = try #require(layout.keyboard)
            #expect(layout.videoFrame == FoldGeometryAdapter.computeLayout(for: mac).videoFrame)
            #expect(trackpad.minY == layout.videoFrame.maxY)
            #expect(trackpad.height >= 120)
            #expect(keyboard.arrangement == .row)
            #expect(keyboard.frame.minY == 493)
            #expect(trackpad.maxY == keyboard.frame.minY)
            #expect(layout.uncoveredBand == nil)
            #expect(trackpad.contains(FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: phone)))
        }
    }

    @Test("An iPad keeps a trackpad in the middle of the keys above its keyboard [control:phone-keyboard-ipad-sides]")
    func iPadKeepsTheTrackpadInTheMiddle() throws {
        let size = CGSize(width: 1210, height: 834)
        let layout = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
            containerSize: size,
            safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
            isKeyboardShown: false,
            isPad: true,
            phoneKeyboardHeight: 400
        ))
        let trackpad = try #require(layout.trackpadFrame)
        #expect(layout.keyboard?.arrangement == .sides)
        #expect(trackpad == CGRect(x: 264, y: 314, width: 682, height: 120))
        #expect(layout.videoFrame.minY == 24)
        #expect(layout.uncoveredBand == 48 ... 260)
        #expect(!layout.canResizePicture)
    }

    @Test("The Shortcut Bar stays above the phone keyboard [control:phone-keyboard-shortcut-bar]", arguments: [
        CGSize(width: 393, height: 852), CGSize(width: 375, height: 667), CGSize(width: 1210, height: 834)
    ])
    func shortcutBarStays(size: CGSize) throws {
        let isPad = size.width > 1000
        let layout = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
            containerSize: size,
            safeArea: EdgeInsets(top: isPad ? 24 : 59, leading: 0, bottom: isPad ? 20 : 34, trailing: 0),
            isKeyboardShown: false,
            isPad: isPad,
            showsShortcutBar: true,
            phoneKeyboardHeight: isPad ? 400 : 335
        ))
        let bar = try #require(layout.shortcutBarFrame)
        let trackpad = try #require(layout.trackpadFrame)
        #expect(bar.height == 48)
        #expect(bar.maxY == trackpad.minY)
        #expect(trackpad.height >= 120)
        let shown = try #require(layout.uncoveredBand)
        #expect(shown.upperBound + layout.videoFrame.minY <= bar.minY)
    }

    @Test("On a phone that is open like a book, the picture moves away from the keys [control:phone-keyboard-book]")
    func bookPoseMovesThePicture() throws {
        let snapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 951, height: 669),
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
            observation: FoldObservation(
                hingePosture: .partiallyOpen,
                hingeAngleDegrees: 120,
                divisionRegion: FoldDivisionRegion(frame: CGRect(x: 465, y: 0, width: 21, height: 669), isActive: true)
            ),
            isKeyboardShown: false,
            phoneKeyboardHeight: 335
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        guard case .vertical = layout.pose else {
            Issue.record("Expected the picture beside the keys")
            return
        }
        let keyboard = try #require(layout.keyboard)
        let band = try #require(layout.uncoveredBand)
        #expect(layout.videoFrame.intersects(keyboard.frame))
        #expect(band.upperBound + layout.videoFrame.minY < keyboard.frame.minY)
    }

    struct FullScreen: Sendable {
        let size: CGSize
        let covered: CGFloat
        let aspect: CGFloat
        var trackpad: CGRect?
    }

    @Test("The key row leaves only the covered side of a closed foldable [control:phone-keyboard-side-inset]")
    func keyRowLeavesOneSide() throws {
        let snapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 466, height: 678),
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            view: .full,
            isKeyboardShown: false,
            phoneKeyboardHeight: 300
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        let keyboard = try #require(layout.keyboard)
        let plan = KeyboardPlan(placement: keyboard, layer: .base, toolbar: .default)
        #expect(plan.keys.allSatisfy { $0.frame.width >= 33 && $0.frame.maxX <= 466 - 84 })
        #expect(CompositionPlace.frame(in: layout)?.minX == 12)
    }

    @Test("In Full, no key and no tool is behind the phone keyboard [control:phone-keyboard-full-place]", arguments: [
        FullScreen(
            size: CGSize(width: 402, height: 874),
            covered: 335,
            aspect: 1.6,
            trackpad: CGRect(x: 0, y: 313, width: 402, height: 180)
        ),
        FullScreen(size: CGSize(width: 402, height: 874), covered: 335, aspect: 0.5),
        FullScreen(size: CGSize(width: 874, height: 402), covered: 210, aspect: 1.6),
        FullScreen(size: CGSize(width: 1210, height: 834), covered: 400, aspect: 1.6)
    ])
    func fullShowsKeysAboveThePhoneKeyboard(item: FullScreen) throws {
        let isLandscape = item.size.width > item.size.height
        let snapshot = FoldGeometrySnapshot(
            containerSize: item.size,
            safeArea: isLandscape ? EdgeInsets(top: 0, leading: 62, bottom: 20, trailing: 62) : Self.phoneInsets,
            view: .full,
            isKeyboardShown: false,
            isPad: item.size.width > 1000,
            pictureAspect: item.aspect,
            phoneKeyboardHeight: item.covered
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        let keyboard = try #require(layout.keyboard)
        let keysTop = item.size.height - item.covered
        let plan = KeyboardPlan(placement: keyboard, layer: .base, toolbar: .default)
        #expect(plan.keys.count == 10)
        #expect(keyboard.frame.width == item.size.width)
        #expect(plan.keys.allSatisfy { $0.frame.minX >= snapshot.safeArea.leading })
        #expect(plan.keys.allSatisfy { $0.frame.maxX <= item.size.width - snapshot.safeArea.trailing })
        for key in plan.keys {
            #expect(key.frame.maxY + keyboard.frame.minY <= keysTop)
            #expect(key.frame.width >= 35 && key.frame.height >= 38)
        }
        let pictureHeight = item.size.width / item.aspect
        let isCovered = pictureHeight > keyboard.frame.minY - snapshot.safeArea.top
        #expect((layout.uncoveredBand != nil) == isCovered)
        let bubble = try #require(CompositionPlace.frame(in: layout))
        #expect(bubble.maxY < keyboard.frame.minY)
        #expect(!isCovered || (layout.uncoveredBand?.upperBound ?? .infinity) + layout.videoFrame.minY < bubble.minY)
        #expect(layout.trackpadFrame == item.trackpad)
        let tool = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
        #expect(tool.y + FoldGeometryAdapter.toolButtonSize / 2 <= keyboard.frame.minY)
        #expect(FoldGeometryAdapter.swapButtonCenter(from: tool, in: layout, snapshot: snapshot).y >= 22)
        #expect(FoldGeometryAdapter.toolListFrame(for: tool, snapshot: snapshot).maxY <= keysTop)
    }

    nonisolated static let displaySizes = [
        CGSize(width: 402, height: 874),
        CGSize(width: 375, height: 667),
        CGSize(width: 466, height: 678),
        CGSize(width: 1133, height: 744),
        CGSize(width: 1210, height: 834)
    ]

    @Test(
        "No keyboard changes the size of the Mac display or of the picture [control:phone-keyboard-display-size]",
        arguments: displaySizes,
        [true, false]
    )
    func keyboardsKeepTheDisplaySize(size: CGSize, showsShortcutBar: Bool) {
        for view in ScreenView.allCases {
            let mac = FoldGeometrySnapshot(
                containerSize: size,
                safeArea: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0),
                view: view,
                isPad: size.width > 1000,
                pictureShare: SplitPictureShare.range.upperBound,
                showsShortcutBar: showsShortcutBar
            )
            var closed = mac
            closed.isKeyboardShown = false
            var phone = closed
            phone.phoneKeyboardHeight = 300
            let fit = FoldGeometryAdapter.displayFit(for: mac)
            #expect(FoldGeometryAdapter.displayFit(for: closed) == fit)
            #expect(FoldGeometryAdapter.displayFit(for: phone) == fit)
            if view == .split, size.height > size.width {
                #expect(FoldGeometryAdapter.displayFit(for: closed.sizingTheDisplay(hasGamepad: true)) == fit)
            }
            if view == .split {
                #expect(FoldGeometryAdapter.computeLayout(for: phone).videoFrame
                    == FoldGeometryAdapter.computeLayout(for: mac).videoFrame)
            }
        }
    }

    @Test("Only a docked phone keyboard covers the app, and a floating one leaves the keys at the bottom")
    func coveredHeight() {
        let window = CGRect(x: 0, y: 0, width: 1210, height: 834)
        let covered = PhoneKeyboardObserverModifier.coveredHeight
        #expect(covered(CGRect(x: 0, y: 434, width: 1210, height: 400), window) == 400)
        #expect(covered(CGRect(x: 0, y: 834, width: 1210, height: 400), window) == nil)
        #expect(covered(CGRect(x: 300, y: 500, width: 320, height: 260), window) == 0)
        #expect(covered(.zero, window) == nil)
        #expect(PhoneKeyboardObserverModifier.isOnScreen(CGRect(x: 300, y: 500, width: 320, height: 260)))
        #expect(!PhoneKeyboardObserverModifier.isOnScreen(CGRect(x: 0, y: 814, width: 1210, height: 20)))
    }

    @Test("A practice card and the keyboard button do not touch [control:phone-keyboard-card-place]", arguments: [
        (CGSize(width: 402, height: 874), 335), (CGSize(width: 375, height: 667), 260),
        (CGSize(width: 1210, height: 834), 400), (CGSize(width: 466, height: 678), 300)
    ] as [(CGSize, CGFloat)])
    func practiceCardLeavesTheButton(size: CGSize, covered: CGFloat) throws {
        for height in [covered, nil] {
            let snapshot = FoldGeometrySnapshot(
                containerSize: size,
                safeArea: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: size.width == 466 ? 84 : 0),
                isKeyboardShown: height == nil,
                isPad: size.width > 1000,
                phoneKeyboardHeight: height
            )
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            let trackpad = try #require(layout.trackpadFrame)
            let tool = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
            let button = FoldGeometryAdapter.swapButtonCenter(from: tool, in: layout, snapshot: snapshot)
            let insets = FoldGeometryAdapter.guideCardInsets(in: layout, snapshot: snapshot, hasSwapButton: true)
            #expect(button.x - FoldGeometryAdapter.swapButtonSize / 2 >= trackpad.maxX - insets.trailing)
            #expect(trackpad.width - insets.leading - insets.trailing >= 300)
            let alone = FoldGeometryAdapter.guideCardInsets(in: layout, snapshot: snapshot, hasSwapButton: false)
            #expect(trackpad.maxX - alone.trailing <= size.width - snapshot.safeArea.trailing)
        }
    }

    @Test("The arrows above the phone keyboard click while one finger moves the pointer [control:phone-keyboard-click]")
    func arrowsClickWhileThePointerMoves() {
        for arrangement in [MacKeyboardView.Arrangement.row, .sides] {
            let still = keys(arrangement, layer: .base)
            let moving = keys(arrangement, layer: .base, arrowsClick: true)
            #expect(still.compactMap(\.cap?.label) == ["Esc", "⇥"] + (arrangement == .row
                    ? ["←", "↓", "↑", "→"] : ["↑", "←", "↓", "→"]))
            #expect(moving.compactMap(\.cap?.label) == ["Esc", "⇥", "Space"])
            #expect(Set(still.compactMap(\.modifier?.rawValue)) == [1, 2, 4, 8])
        }
    }

    @Test("The fn key of the Mac keys does not change the keys above the phone keyboard [control:phone-keyboard-fn]")
    func functionLayerKeepsTheArrows() {
        for arrangement in [MacKeyboardView.Arrangement.row, .sides] {
            #expect(keys(arrangement, layer: .function) == keys(arrangement, layer: .base))
        }
    }

    private func keys(
        _ arrangement: MacKeyboardView.Arrangement,
        layer: MacKeyboardView.Layer,
        arrowsClick: Bool = false
    ) -> [MacKeyboardView.Key] {
        MacKeyboardView.layout(arrangement, layer: layer, arrowsClick: arrowsClick).flatMap(\.rows).flatMap(\.self)
    }
}
