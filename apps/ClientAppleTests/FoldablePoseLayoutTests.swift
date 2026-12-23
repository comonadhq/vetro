import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Foldable Pose Geometry and Mounted Layout", .timeLimit(.minutes(1)))
struct FoldablePoseLayoutTests {
    private struct Phone {
        let size: CGSize
        let top: CGFloat
        let bottom: CGFloat
        let trackpad: CGFloat
    }

    private static let phones = [
        Phone(size: CGSize(width: 375, height: 667), top: 20, bottom: 0, trackpad: 183),
        Phone(size: CGSize(width: 390, height: 844), top: 47, bottom: 34, trackpad: 200),
        Phone(size: CGSize(width: 393, height: 852), top: 59, bottom: 34, trackpad: 200),
        Phone(size: CGSize(width: 402, height: 874), top: 62, bottom: 34, trackpad: 201),
        Phone(size: CGSize(width: 440, height: 956), top: 62, bottom: 34, trackpad: 259)
    ]
    private static let iPads = [
        CGSize(width: 1133, height: 744),
        CGSize(width: 1210, height: 834),
        CGSize(width: 1376, height: 1032)
    ]

    @Test("Split on an iPhone shows picture, keyboard and trackpad with no empty band [control:split-phone-no-bands]")
    func splitOnPhonesShowsEverythingWithNoBands() throws {
        for phone in Self.phones {
            let layout = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
                containerSize: phone.size,
                safeArea: EdgeInsets(top: phone.top, leading: 0, bottom: phone.bottom, trailing: 0)
            ))
            let keyboard = try #require(layout.keyboard)
            let trackpad = try #require(layout.trackpadFrame)
            #expect(layout.pose == .split)
            #expect(layout.videoFrame.minY == phone.top)
            #expect(layout.videoFrame.width == phone.size.width)
            #expect(abs(layout.videoFrame.width / layout.videoFrame.height - 1.6) < 0.01)
            #expect(keyboard.arrangement == .block)
            #expect(trackpad.minY == layout.videoFrame.maxY)
            #expect(trackpad.height >= phone.trackpad)
            #expect(keyboard.frame.minY == trackpad.maxY)
            #expect(keyboard.frame.maxY == phone.size.height)
            #expect(layout.hasZeroOverlap)
            #expect(layout.fitsInside(phone.size))
        }
    }

    @Test("Full gives the Mac the whole screen, and a phone in landscape is always Full [control:full-edge-to-edge]")
    func fullUsesTheWholeScreen() {
        for phone in Self.phones {
            let landscape = CGSize(width: phone.size.height, height: phone.size.width)
            for view in ScreenView.allCases {
                let layout = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
                    containerSize: landscape,
                    view: view,
                    isKeyboardShown: false
                ))
                #expect(layout.pose == .full)
                #expect(layout.videoFrame == CGRect(origin: .zero, size: landscape))
                #expect(layout.controlFrames.isEmpty)
            }
        }
        for size in Self.iPads {
            let layout = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
                containerSize: size,
                view: .full,
                isKeyboardShown: false,
                isPad: true
            ))
            #expect(layout.videoFrame == CGRect(origin: .zero, size: size))
        }
    }

    @Test("Split on an iPad starts at 60 percent and follows the divider [control:split-ipad-share]")
    func splitOnIPadsFollowsTheDivider() throws {
        for size in Self.iPads {
            for (asked, expected) in [(0.6, 0.6), (0.2, 0.45), (0.9, 0.73)] {
                let layout = FoldGeometryAdapter.computeLayout(for: FoldGeometrySnapshot(
                    containerSize: size,
                    isPad: true,
                    pictureShare: asked
                ))
                let halves = try #require(layout.keyboard)
                let trackpad = try #require(layout.trackpadFrame)
                #expect(abs(layout.videoFrame.height / size.height - expected) < 0.01)
                #expect(halves.arrangement == .halves)
                #expect(halves.panels[0].maxX == trackpad.minX)
                #expect(halves.panels[1].minX == trackpad.maxX)
                #expect(trackpad.midX == size.width / 2)
                #expect(trackpad.width >= 400)
                #expect(layout.canResizePicture)
                #expect(layout.hasZeroOverlap)
                let plan = KeyboardPlan(placement: halves, layer: .base, toolbar: .default)
                #expect(plan.keys.allSatisfy { $0.frame.height >= 28 })
            }
        }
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

        let portrait = FoldGeometrySnapshot(
            containerSize: CGSize(width: 402, height: 874),
            safeArea: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0),
            view: .full
        )
        let tall = FoldGeometryAdapter.computeLayout(for: portrait)
        #expect(tall.keyboard?.frame == CGRect(x: 0, y: 514, width: 402, height: 360))
        #expect(tall.videoFrame == CGRect(x: 0, y: 0, width: 402, height: 514))
        #expect(tall.displaySize(on: portrait.containerSize) == CGSize(width: 402, height: 874))

        let pad = FoldGeometrySnapshot(containerSize: CGSize(width: 834, height: 1210), isPad: true)
        let joined = FoldGeometryAdapter.computeLayout(for: pad)
        #expect(joined.keyboard?.arrangement == .joined)
        #expect(joined.trackpadFrame?.minY == joined.videoFrame.maxY)
        #expect(joined.keyboard?.frame.minY == joined.trackpadFrame?.maxY)
    }

    @Test("A fold keeps the picture and the controls clear of the crease [control:client-foldable-poses]")
    func foldsStayClearOfTheCrease() {
        let horizontal = CGRect(x: 0, y: 398, width: 744, height: 24)
        let tabletop = FoldGeometryAdapter.computeLayout(for: snapshot(
            CGSize(width: 744, height: 820),
            posture: .partiallyOpen,
            crease: horizontal
        ))
        #expect(tabletop.pose == .tabletop(creaseFrame: horizontal))
        #expect(tabletop.videoFrame.maxY <= horizontal.minY)
        #expect(tabletop.controlFrames.count == 2)
        #expect(tabletop.controlFrames.allSatisfy { $0.minY >= horizontal.maxY })
        #expect(tabletop.hasZeroOverlap)

        let vertical = CGRect(x: 378, y: 0, width: 24, height: 744)
        let open = FoldGeometryAdapter.computeLayout(for: snapshot(
            CGSize(width: 780, height: 744),
            posture: .fullyOpen,
            crease: vertical
        ))
        #expect(open.pose == .vertical(creaseFrame: vertical))
        #expect(open.videoFrame.maxX <= vertical.minX)
        #expect(open.controlFrames.allSatisfy { $0.minX >= vertical.maxX })
        #expect(open.hasZeroOverlap)

        let tight: [(CGSize, CGRect)] = [
            (CGSize(width: 340, height: 20), CGRect(x: 0, y: 5, width: 340, height: 10)),
            (CGSize(width: 20, height: 340), CGRect(x: 5, y: 0, width: 10, height: 340)),
            (CGSize(width: 340, height: 640), CGRect(x: 165, y: 0, width: 10, height: 640))
        ]
        for (size, crease) in tight {
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot(size, posture: .fullyOpen, crease: crease))
            #expect(layout.creaseFrame == crease)
            #expect(layout.hasZeroOverlap)
            #expect(layout.fitsInside(size))
        }
    }

    @Test(
        "The tool button stays on the trackpad in Split and clear of the menu bar in Full [control:tool-button-place]"
    )
    func toolButtonPlace() throws {
        for phone in Self.phones {
            let split = FoldGeometrySnapshot(containerSize: phone.size)
            let layout = FoldGeometryAdapter.computeLayout(for: split)
            let trackpad = try #require(layout.trackpadFrame)
            #expect(trackpad.contains(FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: split)))
        }
        for size in Self.iPads {
            for isKeyboardShown in [true, false] {
                let full = FoldGeometrySnapshot(
                    containerSize: size,
                    view: .full,
                    isKeyboardShown: isKeyboardShown,
                    isPad: true
                )
                let layout = FoldGeometryAdapter.computeLayout(for: full)
                let center = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: full)
                let radius = FoldGeometryAdapter.toolButtonSize / 2
                let button = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                #expect(button.minY > 40)
                #expect(CGRect(origin: .zero, size: size).contains(button))
                #expect(layout.keyboard?.panels.contains { $0.intersects(button) } != true)
            }
        }
    }

    private func snapshot(_ size: CGSize, posture: DeviceHingePosture, crease: CGRect) -> FoldGeometrySnapshot {
        FoldGeometrySnapshot(
            containerSize: size,
            observation: FoldObservation(
                hingePosture: posture,
                hingeAngleDegrees: posture == .fullyOpen ? 180 : 110,
                divisionRegion: FoldDivisionRegion(frame: crease, isActive: true)
            )
        )
    }

    @Test("Mounted keyboard and trackpad fit inside narrow vertical and crease-reserved fallback panes")
    func mountedKeyboardAndTrackpadFitNarrowFoldablePanes() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Alex Mac", displays: [display], hostInputEnabled: true)

        let narrowSplitCrease = CGRect(x: 190, y: 0, width: 10, height: 640)
        let narrowSplitObservation = FoldObservation(
            hingePosture: .fullyOpen,
            hingeAngleDegrees: 180,
            divisionRegion: FoldDivisionRegion(frame: narrowSplitCrease, isActive: true)
        )
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        try await assertMountedKeyboardFitsPane(
            store: store,
            observation: narrowSplitObservation,
            windowFrame: CGRect(x: 0, y: 0, width: 390, height: 640),
            activeCrease: narrowSplitCrease
        )

        let narrowFallbackCrease = CGRect(x: 165, y: 0, width: 10, height: 640)
        let narrowFallbackObservation = FoldObservation(
            hingePosture: .fullyOpen,
            hingeAngleDegrees: 180,
            divisionRegion: FoldDivisionRegion(frame: narrowFallbackCrease, isActive: true)
        )
        try await assertMountedKeyboardFitsPane(
            store: store,
            observation: narrowFallbackObservation,
            windowFrame: CGRect(x: 0, y: 0, width: 340, height: 640),
            activeCrease: narrowFallbackCrease
        )

        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: false))
        try await assertMountedWorkspaceHasNoOverlap(
            store: store,
            observation: narrowFallbackObservation,
            windowFrame: CGRect(x: 0, y: 0, width: 340, height: 640),
            expectedDisjointCrease: narrowFallbackCrease
        )
    }

    @Test(
        "Mounted WorkspaceRootView separates video and controls across tabletop, vertical, compact, and standard poses"
    )
    func mountedWorkspaceRootViewRendersAllFoldPosesWithoutOverlap() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Alex Mac", displays: [display], hostInputEnabled: true)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: false))

        let horizontalCrease = CGRect(x: 0, y: 310, width: 744, height: 24)
        let tabletopObservation = FoldObservation(
            hingePosture: .partiallyOpen,
            hingeAngleDegrees: 110,
            divisionRegion: FoldDivisionRegion(frame: horizontalCrease, isActive: true)
        )
        try await assertMountedWorkspaceHasNoOverlap(
            store: store,
            observation: tabletopObservation,
            windowFrame: CGRect(x: 0, y: 0, width: 744, height: 800),
            expectedVideoAboveCrease: horizontalCrease
        )

        let verticalCrease = CGRect(x: 378, y: 0, width: 24, height: 744)
        let verticalObservation = FoldObservation(
            hingePosture: .fullyOpen,
            hingeAngleDegrees: 180,
            divisionRegion: FoldDivisionRegion(frame: verticalCrease, isActive: true)
        )
        try await assertMountedWorkspaceHasNoOverlap(
            store: store,
            observation: verticalObservation,
            windowFrame: CGRect(x: 0, y: 0, width: 780, height: 744),
            expectedVideoLeadingCrease: verticalCrease
        )

        let compactObservation = FoldObservation(
            hingePosture: .closed,
            hingeAngleDegrees: 0,
            divisionRegion: nil
        )
        try await assertMountedWorkspaceHasNoOverlap(
            store: store,
            observation: compactObservation,
            windowFrame: CGRect(x: 0, y: 0, width: 320, height: 568)
        )

        try await assertMountedWorkspaceHasNoOverlap(
            store: store,
            observation: .unavailable,
            windowFrame: CGRect(x: 0, y: 0, width: 390, height: 844)
        )
    }
}
