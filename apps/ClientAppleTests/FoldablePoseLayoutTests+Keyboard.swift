import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

extension FoldablePoseLayoutTests {
    @Test("Split keeps the trackpad for each Mac shape, with and without the bar [control:split-keeps-trackpad]")
    func splitKeepsTheTrackpadForEachMacShape() throws {
        for phone in Self.phones {
            for aspect in [1.25, 1.33, 1.6, 2.33] as [CGFloat] {
                for showsShortcutBar in [false, true] {
                    let layout = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
                        containerSize: phone.size,
                        safeArea: EdgeInsets(top: phone.top, leading: 0, bottom: phone.bottom, trailing: 0),
                        pictureAspect: aspect,
                        showsShortcutBar: showsShortcutBar
                    ))
                    #expect(try #require(layout.trackpadFrame).height >= 120, "\(phone.size) \(aspect)")
                    #expect(layout.videoFrame.height >= 160, "\(phone.size) \(aspect)")
                    #expect(layout.hasZeroOverlap)
                }
            }
        }
    }

    @Test("The largest picture keeps the keys and the divider in each wide window [control:split-divider-stays]")
    func largestPictureKeepsTheControls() throws {
        for size in Self.iPads + [CGSize(width: 1024, height: 402), CGSize(width: 1024, height: 600)] {
            for showsShortcutBar in [false, true] {
                let layout = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
                    containerSize: size,
                    safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
                    isPad: true,
                    pictureShare: SplitPictureShare.range.upperBound,
                    showsShortcutBar: showsShortcutBar
                ))
                #expect(layout.canResizePicture)
                #expect(try #require(layout.trackpadFrame).height >= 120, "\(size)")
                let plan = try KeyboardPlan(
                    placement: #require(layout.keyboard),
                    layer: .base,
                    toolbar: .default
                )
                #expect(plan.keys.allSatisfy { $0.frame.height >= 27.5 }, "\(size)")
            }
        }
    }

    @Test("The divider follows the finger from the place where the picture stopped [control:split-divider-start]")
    func dividerStartsFromTheShownPicture() {
        let size = CGSize(width: 1133, height: 744)
        let layout = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
            containerSize: size,
            safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
            isPad: true,
            pictureShare: 0.73,
            showsShortcutBar: true
        ))
        #expect(layout.videoFrame.height == 480)
        let start = layout.reachedShare(of: 0.73, in: size)
        #expect(abs(start - 0.6452) < 0.0001)
        #expect(abs(SplitPictureShare.moved(from: start, by: -74.4, in: 744) - 0.5452) < 0.0001)
        #expect(layout.reachedShare(of: 0.5, in: size) == 0.5)
    }

    @Test("A drag of the divider after a cancelled drag starts from the new place [control:split-divider-cancel]")
    func dividerDragStartsAgain() {
        var drag = SplitDividerDrag()
        #expect(abs(drag.share(stored: 0.6, reached: 0.6, movedBy: -50, in: 1000) - 0.55) < 0.0001)
        #expect(abs(drag.share(stored: 0.55, reached: 0.55, movedBy: -100, in: 1000) - 0.5) < 0.0001)
        drag.finish()
        #expect(abs(drag.share(stored: 0.5, reached: 0.5, movedBy: -2, in: 1000) - 0.498) < 0.0001)
    }

    @Test("A drag to a larger picture never stores a smaller one [control:split-divider-limited]")
    func limitedDividerKeepsTheStoredSize() {
        var drag = SplitDividerDrag()
        #expect(drag.share(stored: 0.6, reached: 0.343, movedBy: 20, in: 402) == 0.6)
        #expect(drag.share(stored: 0.6, reached: 0.343, movedBy: -20, in: 402) == 0.45)
        #expect(drag.share(stored: 0.45, reached: 0.343, movedBy: 0, in: 402) == 0.6)
        drag.finish()
        #expect(abs(drag.share(stored: 0.6, reached: 0.6, movedBy: 40, in: 1000) - 0.64) < 0.0001)
    }

    @Test("The divider takes no touch from the Mac picture or the Shortcut Bar [control:split-divider-area]")
    func dividerStaysOnTheTrackpad() throws {
        for size in Self.iPads + [CGSize(width: 1024, height: 402)] {
            for (isKeyboardShown, showsShortcutBar) in [(false, false), (true, false), (true, true)] {
                let snapshot = FoldGeometrySnapshot(
                    containerSize: size,
                    safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
                    isKeyboardShown: isKeyboardShown,
                    isPad: true,
                    showsShortcutBar: showsShortcutBar
                )
                let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
                let divider = try #require(layout.dividerFrame)
                #expect(try #require(layout.trackpadFrame).contains(divider), "\(size)")
                let button = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
                #expect(divider.maxX < button.x - FoldGeometryAdapter.toolButtonSize / 2, "\(size)")
            }
        }
    }

    @MainActor
    @Test("Reduce Motion changes the layout with no movement [control:layout-reduce-motion]")
    func reduceMotionStopsTheLayoutAnimation() {
        #expect(WorkspaceRootView.layoutAnimation(reduceMotion: true) == nil)
        #expect(WorkspaceRootView.layoutAnimation(reduceMotion: false) != nil)
    }

    @Test("The list of tools stays inside each window and clear of the button [control:tool-list-fits]")
    func toolListStaysInsideTheWindow() {
        let sizes = Self.phones.map(\.size) + Self.phones.map { CGSize(width: $0.size.height, height: $0.size.width) }
            + Self.iPads + [(320, 480), (507, 800), (597, 417), (1024, 402)].map { CGSize(width: $0, height: $1) }
        for size in sizes {
            for view in ScreenView.allCases {
                let (snapshot, button) = toolButton(
                    in: size,
                    view: view,
                    isPad: size.width >= 1000 || size.height < 500
                )
                let list = FoldGeometryAdapter.toolListFrame(for: button, snapshot: snapshot)
                let radius = FoldGeometryAdapter.toolButtonSize / 2
                let circle = CGRect(x: button.x - radius, y: button.y - radius, width: radius * 2, height: radius * 2)
                let safe = CGRect(x: 0, y: 24, width: size.width, height: size.height - 44)
                #expect(safe.contains(list), "\(size) \(view)")
                #expect(!list.intersects(circle), "\(size) \(view)")
                #expect(list.height >= 160 && list.width >= 230, "\(size) \(view)")
            }
        }
    }

    @Test("A short window places controls beside the button [control:tool-fan-short-window]")
    func shortWindowShowsTheList() {
        let (short, low) = toolButton(in: CGSize(width: 597, height: 417), view: .split, isPad: true)
        #expect(low == CGPoint(x: 559, y: 117))
        #expect(FoldGeometryAdapter.toolListFrame(for: low, snapshot: short)
            == CGRect(x: 12, y: 32, width: 513, height: 357))
        for size in Self.phones.map(\.size) + Self.iPads {
            for view in ScreenView.allCases {
                let (snapshot, button) = toolButton(in: size, view: view, isPad: size.width >= 700)
                let space = FoldGeometryAdapter.toolListFrame(for: button, snapshot: snapshot)
                #expect(space.width >= 240 && space.height >= 300, "\(size) \(view) \(space)")
            }
        }
    }

    @Test("The closed cover has room beside the V button for tools and displays")
    func closedCoverUsesTheFreeHeight() {
        let cover = FoldGeometrySnapshot(
            containerSize: CGSize(width: 678, height: 466),
            safeArea: EdgeInsets(top: 0, leading: 84, bottom: 20, trailing: 0),
            observation: FoldObservation(hingePosture: .closed, hingeAngleDegrees: 0, divisionRegion: nil),
            view: .full
        )
        let button = CGPoint(x: 640, y: 202)
        let menu = FoldGeometryAdapter.toolListFrame(for: button, snapshot: cover)
        #expect(menu.height >= 400)
        #expect(menu.maxX <= button.x - FoldGeometryAdapter.toolButtonSize / 2)
        #expect(menu.minX >= cover.safeArea.leading)
        let preferred = ScreenSetup.firstUse(isPad: false)
        let controls = FunctionFacts(canSplit: FoldGeometryAdapter.canSplit(cover))
        #expect(!controls.isSelected(.split, in: preferred))
        #expect(controls.isSelected(.pointer, in: preferred))
        #expect(FunctionFacts(canSplit: true).isSelected(.split, in: preferred))
    }

    @Test("Each tool has one named place in the controls [control:tool-fan-names]")
    func controlsKeepEveryTool() {
        let facts = FunctionFacts(isConnected: true)
        let setup = ScreenSetup.firstUse(isPad: false)
        let options = facts.fingerOptions(in: setup) + facts.viewOptions(in: setup)
        let rows = [ScreenTool.keyboard] + SessionToolGroup.pages
        #expect(options.compactMap { ScreenTool(rawValue: $0.id) } + rows == ScreenTool.allCases)
        #expect(SessionToolGroup.pages.allSatisfy { $0.detail != nil })
        let names = (options.map(\.title) + rows.map(\.title)).map { String(localized: $0) }
        #expect(Set(names).count == ScreenTool.allCases.count + 1)
        #expect(names.allSatisfy { !$0.isEmpty })
    }

    private func toolButton(
        in size: CGSize,
        view: ScreenView,
        isPad: Bool
    ) -> (snapshot: FoldGeometrySnapshot, center: CGPoint) {
        let snapshot = FoldGeometrySnapshot(
            containerSize: size,
            safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
            view: view,
            isPad: isPad
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        return (snapshot, FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot))
    }

    @Test("An iPhone that turns to landscape in Split gets the picture of Full [control:full-in-phone-landscape]")
    func phoneLandscapeIsFullForEachSetup() {
        let turned = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
            containerSize: CGSize(width: 874, height: 402),
            view: .split
        ))
        let upright = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
            containerSize: CGSize(width: 402, height: 874),
            view: .split
        ))
        let touch = ScreenSetup(model: .touch, view: .split, isKeyboardShown: true)
        let pointer = ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true)
        #expect(turned.pose == .full)
        #expect(!turned.showsPointer(for: touch))
        #expect(turned.showsPointer(for: pointer))
        #expect(upright.pose == .split)
        #expect(upright.showsPointer(for: touch))
    }

    @Test("Keys sit at the thumbs in landscape, and a phone in portrait keeps one block [control:full-keyboard-place]")
    func keyboardPlaceInFull() throws {
        let landscape = FoldGeometrySnapshot(
            containerSize: CGSize(width: 874, height: 402),
            safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
            view: .full
        )
        let wide = FoldGeometryAdapter.computeLayout(for: landscape)
        let halves = try #require(wide.keyboard)
        #expect(halves.arrangement == .halves)
        #expect(halves.panels == [
            CGRect(x: 62, y: 179, width: 270, height: 202),
            CGRect(x: 542, y: 179, width: 270, height: 202)
        ])
        #expect(wide.videoFrame == CGRect(x: 0, y: 0, width: 874, height: 402))
        #expect(FoldGeometryAdapter.toolButtonCenter(for: wide, snapshot: landscape) == CGPoint(x: 437, y: 343))

        var portrait = FoldGeometrySnapshot(
            containerSize: CGSize(width: 402, height: 874),
            safeArea: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0),
            view: .full
        )
        let short = FoldGeometryAdapter.computeLayout(for: portrait)
        #expect(short.pose == .split)
        #expect(short.keyboard?.frame == CGRect(x: 0, y: 514, width: 402, height: 360))
        #expect(short.videoFrame == CGRect(x: 0, y: 62, width: 402, height: 251))
        #expect(short.trackpadFrame == CGRect(x: 0, y: 313, width: 402, height: 201))
        #expect(FoldGeometryAdapter.displayFit(for: portrait).region == CGSize(width: 402, height: 750))
        portrait.pictureAspect = 402.0 / 750
        let tall = FoldGeometryAdapter.computeLayout(for: portrait)
        #expect(tall.pose == .full && tall.trackpadFrame == nil)
        #expect(tall.keyboard?.frame == CGRect(x: 0, y: 610, width: 402, height: 264))
        #expect(tall.videoFrame == CGRect(x: 0, y: 0, width: 402, height: 610))
        #expect(FoldGeometryAdapter.displayFit(for: portrait).region == CGSize(width: 402, height: 750))

        let pad = FoldGeometrySnapshot(containerSize: CGSize(width: 834, height: 1210), isPad: true)
        let joined = FoldGeometryAdapter.computeLayout(for: pad)
        #expect(joined.keyboard?.arrangement == .joined)
        #expect(joined.trackpadFrame?.minY == joined.videoFrame.maxY)
        #expect(joined.keyboard?.frame.minY == joined.trackpadFrame?.maxY)
    }

    @Test("Keys never overlap in Full, also in a small iPad window [control:full-keyboard-fits]")
    func fullKeyboardFitsEachWindow() throws {
        for width in stride(from: CGFloat(320), through: 1376, by: 11) {
            for (height, isPad) in [(CGFloat(402), false), (834, true)] {
                let snapshot = FoldGeometrySnapshot(
                    containerSize: CGSize(width: width, height: height),
                    view: .full,
                    isPad: isPad,
                    showsShortcutBar: true
                )
                let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
                let panels = try #require(layout.keyboard?.panels)
                let bar = try #require(layout.shortcutBarFrame)
                let radius = FoldGeometryAdapter.toolButtonSize / 2
                let center = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
                let button = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                let screen = CGRect(origin: .zero, size: snapshot.containerSize)
                #expect(panels.count == 1 || !panels[0].intersects(panels[1]), "\(width)")
                #expect(!panels.contains { $0.intersects(button) || $0.intersects(bar) }, "\(width)")
                #expect(!bar.intersects(button), "\(width)")
                #expect(screen.contains(button) && screen.contains(bar), "\(width)")
            }
        }
    }

    @Test("The Shortcut Bar takes its height from the trackpad and never from the keys [control:shortcut-bar-place]")
    func shortcutBarPlace() throws {
        for size in Self.phones.map(\.size) + Self.iPads {
            var snapshot = FoldGeometrySnapshot(containerSize: size, isPad: size.width > 500)
            let plain = FoldGeometryAdapter.computeLayout(for: snapshot)
            snapshot.showsShortcutBar = true
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            let bar = try #require(layout.shortcutBarFrame)
            let trackpad = try #require(layout.trackpadFrame)
            #expect(layout.keyboard == plain.keyboard)
            #expect(bar.maxY == trackpad.minY)
            #expect(bar.minY == plain.trackpadFrame?.minY)
            #expect(trackpad.contains(FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)))
        }
    }
}
