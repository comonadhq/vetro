import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Foldable Pose Geometry and Mounted Layout", .timeLimit(.minutes(1)))
struct FoldablePoseLayoutTests {
    @Test(
        "FoldGeometryAdapter resolves foldable poses without overlap [control:client-foldable-poses]"
    )
    func foldGeometryAdapterResolvesAllPosesWithoutOverlap() {
        let standardSnapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 390, height: 844),
            hingePosture: .unavailable,
            hingeAngleDegrees: nil,
            divisionRegion: nil,
            isCompactWidth: false
        )
        let standardLayout = FoldGeometryAdapter.computeLayout(for: standardSnapshot)
        #expect(standardLayout.pose == .standard)
        #expect(standardLayout.hasZeroOverlap)
        #expect(standardLayout.fitsInside(standardSnapshot.containerSize))
        #expect(standardLayout.utilityStripFrame.maxY <= standardLayout.videoFrame.minY)
        #expect(standardLayout.videoFrame.maxY <= standardLayout.controlsFrame.minY)

        let horizontalCrease = CGRect(x: 0, y: 398, width: 744, height: 24)
        let tabletopSnapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 744, height: 820),
            hingePosture: .partiallyOpen,
            hingeAngleDegrees: 110,
            divisionRegion: FoldDivisionRegion(frame: horizontalCrease, isActive: true),
            isCompactWidth: false
        )
        let tabletopLayout = FoldGeometryAdapter.computeLayout(for: tabletopSnapshot)
        #expect(tabletopLayout.pose == .tabletop(creaseFrame: horizontalCrease))
        #expect(tabletopLayout.hasZeroOverlap)
        #expect(tabletopLayout.fitsInside(tabletopSnapshot.containerSize))
        #expect(tabletopLayout.videoFrame.maxY <= horizontalCrease.minY)
        #expect(tabletopLayout.utilityStripFrame.minY >= horizontalCrease.maxY)
        #expect(tabletopLayout.controlsFrame.minY >= tabletopLayout.utilityStripFrame.maxY)

        let verticalCrease = CGRect(x: 378, y: 0, width: 24, height: 744)
        let verticalSnapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 780, height: 744),
            hingePosture: .fullyOpen,
            hingeAngleDegrees: 180,
            divisionRegion: FoldDivisionRegion(frame: verticalCrease, isActive: true),
            isCompactWidth: false
        )
        let verticalLayout = FoldGeometryAdapter.computeLayout(for: verticalSnapshot)
        #expect(verticalLayout.pose == .vertical(creaseFrame: verticalCrease))
        #expect(verticalLayout.hasZeroOverlap)
        #expect(verticalLayout.fitsInside(verticalSnapshot.containerSize))
        #expect(verticalLayout.videoFrame.maxX <= verticalCrease.minX)
        #expect(verticalLayout.utilityStripFrame.minX >= verticalCrease.maxX)
        #expect(verticalLayout.controlsFrame.minX >= verticalCrease.maxX)

        let compactSnapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 320, height: 568),
            hingePosture: .closed,
            hingeAngleDegrees: 0,
            divisionRegion: nil,
            isCompactWidth: true
        )
        let compactLayout = FoldGeometryAdapter.computeLayout(for: compactSnapshot)
        #expect(compactLayout.pose == .compact)
        #expect(compactLayout.hasZeroOverlap)
        #expect(compactLayout.fitsInside(compactSnapshot.containerSize))
    }

    @Test("Inactive division region or narrow vertical crease falls back safely without clipping")
    func inactiveOrNarrowDivisionFallsBackWithoutClipping() {
        let inactiveSnapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 744, height: 820),
            hingePosture: .partiallyOpen,
            hingeAngleDegrees: 100,
            divisionRegion: FoldDivisionRegion(frame: CGRect(x: 0, y: 400, width: 744, height: 20), isActive: false),
            isCompactWidth: false
        )
        #expect(FoldGeometryAdapter.resolvePose(from: inactiveSnapshot) == .standard)

        let narrowVerticalSnapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 340, height: 640),
            hingePosture: .fullyOpen,
            hingeAngleDegrees: 180,
            divisionRegion: FoldDivisionRegion(frame: CGRect(x: 165, y: 0, width: 10, height: 640), isActive: true),
            isCompactWidth: true
        )
        let layout = FoldGeometryAdapter.computeLayout(for: narrowVerticalSnapshot)
        #expect(layout.pose == .compact)
        #expect(layout.hasZeroOverlap)
        #expect(layout.fitsInside(narrowVerticalSnapshot.containerSize))
    }

    @Test(
        "Mounted WorkspaceRootView separates video and controls across tabletop, vertical, compact, and standard poses"
    )
    func mountedWorkspaceRootViewRendersAllFoldPosesWithoutOverlap() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Alex Mac", displays: [display], hostInputEnabled: true)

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

    private func assertMountedWorkspaceHasNoOverlap(
        store: WorkspaceStore,
        observation: FoldObservation,
        windowFrame: CGRect,
        expectedVideoAboveCrease: CGRect? = nil,
        expectedVideoLeadingCrease: CGRect? = nil
    ) async throws {
        try await TestWindowLease.withWindow(frame: windowFrame) { window in
            var measured = WorkspaceMeasuredFrames()
            let host = UIHostingController(
                rootView: WorkspaceRootView(
                    store: store,
                    foldObservationOverride: observation,
                    onMeasuredFramesChange: { measured = $0 }
                )
            )
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                window.layoutIfNeeded()
                guard let videoView = Self.firstSubview(ofType: IndirectPointerCaptureUIView.self, in: window),
                      let trackpadView = Self.firstSubview(ofType: TrackpadControlUIView.self, in: window)
                else {
                    return false
                }
                return videoView.bounds.width > 10
                    && trackpadView.bounds.width > 10
                    && measured.utilityStripFrame.width > 10
            }

            let safeInsets = host.view.safeAreaInsets
            let safeOrigin = CGPoint(x: safeInsets.left, y: safeInsets.top)
            let videoView = try #require(Self.firstSubview(ofType: IndirectPointerCaptureUIView.self, in: window))
            let trackpadView = try #require(Self.firstSubview(ofType: TrackpadControlUIView.self, in: window))
            let videoRect = videoView.convert(videoView.bounds, to: window)
                .offsetBy(dx: -safeOrigin.x, dy: -safeOrigin.y)
            let trackpadRect = trackpadView.convert(trackpadView.bounds, to: window)
                .offsetBy(dx: -safeOrigin.x, dy: -safeOrigin.y)
            let stripRect = measured.utilityStripFrame
            let safeSize = CGSize(
                width: windowFrame.width - safeInsets.left - safeInsets.right,
                height: windowFrame.height - safeInsets.top - safeInsets.bottom
            )
            let safeBounds = CGRect(origin: .zero, size: safeSize)

            #expect(stripRect.width > 100)
            #expect(stripRect.height >= 24)
            #expect(videoRect.width > 100)
            #expect(videoRect.height > 80)
            #expect(trackpadRect.width > 100)
            #expect(trackpadRect.height > 80)
            #expect(videoRect.intersects(trackpadRect) == false)
            #expect(stripRect.intersects(videoRect) == false)
            #expect(stripRect.intersects(trackpadRect) == false)
            #expect(safeBounds.insetBy(dx: -1, dy: -1).contains(stripRect))
            #expect(safeBounds.insetBy(dx: -1, dy: -1).contains(videoRect))
            #expect(safeBounds.insetBy(dx: -1, dy: -1).contains(trackpadRect))

            if let horizontalCrease = expectedVideoAboveCrease {
                #expect(videoRect.maxY <= horizontalCrease.minY + 1)
                #expect(stripRect.minY >= horizontalCrease.maxY - 1)
                #expect(trackpadRect.minY >= horizontalCrease.maxY - 1)
            }
            if let verticalCrease = expectedVideoLeadingCrease {
                #expect(videoRect.maxX <= verticalCrease.minX + 1)
                #expect(stripRect.minX >= verticalCrease.maxX - 1)
                #expect(trackpadRect.minX >= verticalCrease.maxX - 1)
            }
        }
    }

    private static func firstSubview<T: UIView>(ofType type: T.Type, in root: UIView) -> T? {
        if let match = root as? T {
            return match
        }
        for child in root.subviews {
            if let match = firstSubview(ofType: type, in: child) {
                return match
            }
        }
        return nil
    }

    private func waitUntilMainActor(
        timeout: Duration = .seconds(5),
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for foldable layout view frames")
                throw ProtocolError.invalidState(expected: "layout frames ready", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
