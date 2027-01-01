import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

@Suite("The approval panel stands beside the Mac picture")
@MainActor
struct ApprovalPlacementTests {
    private static func insets(of phone: FoldablePoseLayoutTests.Phone, isSideways: Bool) -> EdgeInsets {
        guard isSideways else {
            return EdgeInsets(top: phone.top, leading: 0, bottom: phone.bottom, trailing: 0)
        }
        let side = phone.bottom > 0 ? phone.top : 0
        return EdgeInsets(top: 0, leading: side, bottom: phone.bottom > 0 ? 21 : 0, trailing: side)
    }

    private static var snapshots: [FoldGeometrySnapshot] {
        let upright = FoldablePoseLayoutTests.phones.map { ($0.size, insets(of: $0, isSideways: false), false) }
        let sideways = FoldablePoseLayoutTests.phones.map {
            (CGSize(width: $0.size.height, height: $0.size.width), insets(of: $0, isSideways: true), false)
        }
        let pads = FoldablePoseLayoutTests.iPads.flatMap { size in
            [size, CGSize(width: size.height, height: size.width)].map {
                ($0, EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), true)
            }
        }
        return (upright + sideways + pads).flatMap { size, insets, isPad in
            ScreenView.allCases.flatMap { view in
                [true, false].map { isKeyboardShown in
                    FoldGeometrySnapshot(
                        containerSize: size,
                        safeArea: insets,
                        view: view,
                        isKeyboardShown: isKeyboardShown,
                        isPad: isPad,
                        showsShortcutBar: true
                    )
                }
            }
        }
    }

    @Test("On each screen, the panel is beside the picture and inside the screen [control:approval-panel-beside]")
    func panelIsBesideThePicture() {
        for snapshot in Self.snapshots {
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            let place = FoldGeometryAdapter.approvalPlacement(for: layout, snapshot: snapshot, isLargeText: false)
            let screen = CGRect(origin: .zero, size: snapshot.containerSize)

            #expect(!place.coversPicture, "\(snapshot.containerSize) \(snapshot.view)")
            #expect(!place.panel.intersects(place.picture), "\(snapshot.containerSize) \(snapshot.view)")
            #expect(screen.contains(place.panel) && screen.contains(place.picture))
            #expect(place.panel.minY >= snapshot.safeArea.top)
            #expect(place.panel.width >= 320 && place.panel.height >= 300)
            #expect(place.picture.width >= 280 && place.picture.height >= 200)
        }
    }

    @Test("A panel with a text field leaves space for the keyboard [control:ask-text-place]")
    func textFieldHasSpaceForTheKeyboard() {
        for snapshot in Self.snapshots {
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            let place = FoldGeometryAdapter.approvalPlacement(
                for: layout, snapshot: snapshot, isLargeText: false, needsKeyboard: true
            )
            #expect(place.coversPicture || place.panel.height >= 520, "\(snapshot.containerSize) \(snapshot.view)")
        }
    }

    @Test("In Split on an iPhone, the picture does not move when the panel opens [control:approval-picture-stays]")
    func pictureDoesNotMoveInSplit() {
        for phone in FoldablePoseLayoutTests.phones {
            let snapshot = FoldGeometrySnapshot(
                containerSize: phone.size,
                safeArea: Self.insets(of: phone, isSideways: false)
            )
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            let place = FoldGeometryAdapter.approvalPlacement(for: layout, snapshot: snapshot, isLargeText: false)

            #expect(place.picture == layout.videoFrame)
            #expect(place.panel == CGRect(
                x: 0,
                y: layout.videoFrame.maxY,
                width: phone.size.width,
                height: phone.size.height - layout.videoFrame.maxY
            ))
        }
    }

    @Test("An open foldable gives a short command enough height to approve it at once [control:approval-open-foldable]")
    func openFoldableShowsTheWholeCommand() {
        for top in [CGFloat(0), 52] {
            let snapshot = FoldGeometrySnapshot(
                containerSize: CGSize(width: 669, height: 951),
                safeArea: EdgeInsets(top: top, leading: 0, bottom: 21, trailing: 0)
            )
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            let place = FoldGeometryAdapter.approvalPlacement(for: layout, snapshot: snapshot, isLargeText: false)

            #expect(!place.coversPicture && place.panel.height >= 520)
            #expect(place.picture.minY == layout.videoFrame.minY && place.picture.height >= 300)
            #expect(place.picture.maxY == place.panel.minY)
        }
    }

    @Test("At the largest text sizes, the panel takes the whole screen below the top [control:approval-large-text]")
    func largeTextTakesTheScreen() {
        for snapshot in Self.snapshots {
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            let place = FoldGeometryAdapter.approvalPlacement(for: layout, snapshot: snapshot, isLargeText: true)

            #expect(place.coversPicture)
            #expect(place.panel == FoldGeometryAdapter.belowTopInset(snapshot))
        }
    }

    @Test("A foldable that is half open shows the panel on the half below the crease")
    func tabletopShowsThePanelBelowTheCrease() {
        let crease = CGRect(x: 0, y: 430, width: 700, height: 24)
        let snapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 700, height: 900),
            observation: FoldObservation(
                hingePosture: .partiallyOpen,
                hingeAngleDegrees: 110,
                divisionRegion: FoldDivisionRegion(frame: crease, isActive: true)
            )
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        let place = FoldGeometryAdapter.approvalPlacement(for: layout, snapshot: snapshot, isLargeText: false)

        #expect(!place.coversPicture)
        #expect(place.picture.maxY <= crease.minY)
        #expect(place.panel.minY >= crease.maxY)
    }
}
