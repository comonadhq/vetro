import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

extension FoldablePoseLayoutTests {
    private static let zooms = Array(stride(from: CGFloat(1), through: 8, by: 0.1))

    private struct Keys {
        let isMacShown: Bool
        var covered: CGFloat?

        static let all = [Self(isMacShown: true), Self(isMacShown: false), Self(isMacShown: false, covered: 335)]
    }

    private func snapshot(
        of phone: Phone,
        keys: Keys,
        hasBar: Bool,
        view: ScreenView = .split,
        aspect: CGFloat = 1.6
    ) -> FoldGeometrySnapshot {
        FoldGeometrySnapshot(
            containerSize: phone.size,
            safeArea: EdgeInsets(top: phone.top, leading: 0, bottom: phone.bottom, trailing: 0),
            view: view,
            isKeyboardShown: keys.isMacShown,
            pictureAspect: aspect,
            showsShortcutBar: hasBar,
            phoneKeyboardHeight: keys.covered
        )
    }

    private func pill(in layout: WorkspaceLayoutRects, _ snapshot: FoldGeometrySnapshot) -> CGRect? {
        SessionPlaces(layout: layout, snapshot: snapshot).frame(of: .zoomPill)
    }

    @Test("A zoomed picture takes free trackpad height and moves no key or button [control:split-grows-with-zoom]")
    func zoomedPictureTakesFreeHeight() throws {
        for phone in Self.phones {
            for keys in Keys.all {
                for (hasBar, view) in [(false, ScreenView.split), (true, .split), (false, .full), (true, .full)] {
                    var next = snapshot(of: phone, keys: keys, hasBar: hasBar, view: view)
                    let first = FoldGeometryAdapter.computeLayout(for: next)
                    let button = FoldGeometryAdapter.toolButtonCenter(for: first, snapshot: next)
                    let swap = FoldGeometryAdapter.swapButtonCenter(from: button, in: first, snapshot: next)
                    let firstPill = try #require(pill(in: first, next))
                    var height = first.videoFrame.height
                    for zoom in Self.zooms {
                        next.zoom = zoom
                        let name = "\(phone.size), keys \(keys), bar \(hasBar), \(view), \(zoom)"
                        let layout = FoldGeometryAdapter.computeLayout(for: next)
                        #expect(layout.pose == first.pose, "\(name)")
                        #expect(layout.keyboard == first.keyboard, "\(name)")
                        #expect(layout.videoFrame.origin == first.videoFrame.origin, "\(name)")
                        #expect(layout.videoFrame.height >= height, "\(name)")
                        #expect(layout.videoFrame.height <= first.videoFrame.height * zoom + 0.5, "\(name)")
                        #expect(layout.fitsInside(phone.size), "\(name)")
                        #expect(FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: next) == button, "\(name)")
                        #expect(
                            FoldGeometryAdapter.swapButtonCenter(from: button, in: layout, snapshot: next) == swap,
                            "\(name)"
                        )
                        #expect(pill(in: layout, next) == firstPill, "\(name)")
                        height = layout.videoFrame.height
                        guard let trackpad = layout.trackpadFrame else {
                            #expect(layout == first, "\(name)")
                            continue
                        }
                        let isCoveredAtFirst = first.trackpadFrame.map { $0.minY < first.videoFrame.maxY } ?? false
                        #expect(layout.hasZeroOverlap || isCoveredAtFirst, "\(name)")
                        #expect(trackpad.maxY == first.trackpadFrame?.maxY, "\(name)")
                        #expect(trackpad.height >= min(120, first.trackpadFrame?.height ?? 120), "\(name)")
                        #expect(
                            layout.keyboard != nil || layout.videoFrame.height <= (phone.size.height - phone.top) / 2,
                            "\(name)"
                        )
                        #expect(layout.shortcutBarFrame.map { $0.maxY == trackpad.minY } ?? true, "\(name)")
                    }
                }
            }
        }
    }

    @Test("The picture of a 402 x 874 phone grows to these heights [control:split-zoom-heights]")
    func grownHeights() {
        let phone = Self.phones[3]
        for (keys, heights) in zip(Keys.all, [[284, 332], [406, 406], [263, 311]] as [[CGFloat]]) {
            for (hasBar, height) in zip([true, false], heights) {
                var snapshot = snapshot(of: phone, keys: keys, hasBar: hasBar)
                #expect(FoldGeometryAdapter.computeLayout(for: snapshot).videoFrame.height == 251, "\(keys)")
                snapshot.zoom = 2
                #expect(FoldGeometryAdapter.computeLayout(for: snapshot).videoFrame.height == height, "\(keys)")
            }
        }
    }

    @Test("An iPad, a fold and the gamepad keep the picture region at each zoom [control:split-zoom-kept]")
    func otherScreensKeepTheRegion() {
        let crease = FoldObservation(
            hingePosture: .partiallyOpen,
            hingeAngleDegrees: 110,
            divisionRegion: FoldDivisionRegion(frame: CGRect(x: 0, y: 398, width: 744, height: 24), isActive: true)
        )
        let still = Self.iPads.map { FoldGeometrySnapshot(containerSize: $0, isPad: true) } + [
            FoldGeometrySnapshot(containerSize: CGSize(width: 834, height: 1210), isPad: true),
            FoldGeometrySnapshot(containerSize: CGSize(width: 744, height: 820), observation: crease),
            FoldGeometrySnapshot(containerSize: CGSize(width: 874, height: 402)),
            snapshot(of: Self.phones[3], keys: Keys.all[0], hasBar: true).playing(hasGamepad: true)
        ]
        for snapshot in still {
            var zoomed = snapshot
            zoomed.zoom = 4
            if snapshot.hasGamepad {
                zoomed = zoomed.playing(hasGamepad: true)
            }
            #expect(
                FoldGeometryAdapter.computeLayout(for: zoomed) == FoldGeometryAdapter.computeLayout(for: snapshot),
                "\(snapshot.containerSize)"
            )
        }
    }

    @Test("An answer keeps its height when the picture is zoomed [control:split-zoom-answer]")
    func answerKeepsItsHeight() {
        for phone in Self.phones {
            for keys in Keys.all {
                let snapshot = snapshot(of: phone, keys: keys, hasBar: true)
                var zoomed = snapshot
                zoomed.zoom = 3
                let places = [snapshot, zoomed].map { snapshot in
                    FoldGeometryAdapter.approvalPlacement(
                        for: FoldGeometryAdapter.computeLayout(for: snapshot),
                        snapshot: snapshot,
                        isLargeText: false
                    )
                }
                #expect(places[0] == places[1], "\(phone.size), keys \(keys)")
            }
        }
    }

    @Test("Full with keys is Split while a trackpad fits above the keys [control:full-keyboard-is-split]")
    func fullWithKeysIsSplit() {
        for phone in Self.phones {
            for keys in Keys.all {
                for aspect in [1.6, 4.0 / 3.0, 0.54] as [CGFloat] {
                    for hasBar in [false, true] {
                        let full = snapshot(of: phone, keys: keys, hasBar: hasBar, view: .full, aspect: aspect)
                        var split = full
                        split.view = .split
                        let name = "\(phone.size), keys \(keys), \(aspect), bar \(hasBar)"
                        let layout = FoldGeometryAdapter.computeLayout(for: full)
                        let rowsTop = keys.covered.map { phone.size.height - $0 - 46 }
                        let keysTop = rowsTop ?? layout.keyboard?.frame.minY ?? 0
                        let spare = keysTop - phone.top - phone.size.width / aspect
                        guard layout.keyboard != nil, spare >= 160 else {
                            #expect(layout.pose == .full, "\(name)")
                            #expect(layout.trackpadFrame == nil, "\(name)")
                            #expect(
                                layout.keyboard != nil
                                    || layout.videoFrame == CGRect(origin: .zero, size: phone.size),
                                "\(name)"
                            )
                            continue
                        }
                        #expect(layout == FoldGeometryAdapter.computeLayout(for: split), "\(name)")
                        #expect(layout.trackpadFrame != nil, "\(name)")
                    }
                }
            }
        }
    }
}
