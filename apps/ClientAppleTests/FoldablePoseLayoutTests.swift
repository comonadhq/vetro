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

        let narrowCrease = CGRect(x: 165, y: 0, width: 10, height: 640)
        let narrowVerticalSnapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 340, height: 640),
            hingePosture: .fullyOpen,
            hingeAngleDegrees: 180,
            divisionRegion: FoldDivisionRegion(frame: narrowCrease, isActive: true),
            isCompactWidth: true
        )
        let layout = FoldGeometryAdapter.computeLayout(for: narrowVerticalSnapshot)
        #expect(layout.pose == .compact)
        #expect(layout.creaseFrame == narrowCrease)
        #expect(layout.hasZeroOverlap)
        #expect(layout.fitsInside(narrowVerticalSnapshot.containerSize))
        #expect(layout.utilityStripFrame.intersects(narrowCrease) == false)
        #expect(layout.videoFrame.intersects(narrowCrease) == false)
        #expect(layout.controlsFrame.intersects(narrowCrease) == false)

        let shortHorizontalCrease = CGRect(x: 0, y: 135, width: 340, height: 10)
        let shortHorizontalSnapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 340, height: 280),
            hingePosture: .partiallyOpen,
            hingeAngleDegrees: 100,
            divisionRegion: FoldDivisionRegion(frame: shortHorizontalCrease, isActive: true),
            isCompactWidth: true
        )
        let shortLayout = FoldGeometryAdapter.computeLayout(for: shortHorizontalSnapshot)
        #expect(shortLayout.creaseFrame == shortHorizontalCrease)
        #expect(shortLayout.hasZeroOverlap)
        #expect(shortLayout.fitsInside(shortHorizontalSnapshot.containerSize))

        let tightCases: [(CGSize, CGRect)] = [
            (CGSize(width: 340, height: 20), CGRect(x: 0, y: 5, width: 340, height: 10)),
            (CGSize(width: 340, height: 14), CGRect(x: 0, y: 2, width: 340, height: 10)),
            (CGSize(width: 20, height: 340), CGRect(x: 5, y: 0, width: 10, height: 340)),
            (CGSize(width: 20, height: 8), CGRect(x: 5, y: 0, width: 10, height: 8)),
            (CGSize(width: 8, height: 20), CGRect(x: 0, y: 5, width: 8, height: 10))
        ]
        for (size, crease) in tightCases {
            let snapshot = FoldGeometrySnapshot(
                containerSize: size,
                hingePosture: .partiallyOpen,
                hingeAngleDegrees: 100,
                divisionRegion: FoldDivisionRegion(frame: crease, isActive: true),
                isCompactWidth: true
            )
            let tightLayout = FoldGeometryAdapter.computeLayout(for: snapshot)
            #expect(tightLayout.creaseFrame == crease)
            #expect(tightLayout.hasZeroOverlap)
            #expect(tightLayout.fitsInside(size))
            #expect(tightLayout.utilityStripFrame.intersects(crease) == false)
            #expect(tightLayout.videoFrame.intersects(crease) == false)
            #expect(tightLayout.controlsFrame.intersects(crease) == false)
        }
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
        store.inputMode = .macKeyboard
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

        store.inputMode = .trackpad
        try await assertMountedWorkspaceHasNoOverlap(
            store: store,
            observation: narrowFallbackObservation,
            windowFrame: CGRect(x: 0, y: 0, width: 340, height: 640),
            expectedDisjointCrease: narrowFallbackCrease
        )

        let shortCrease = CGRect(x: 0, y: 135, width: 340, height: 10)
        let shortObservation = FoldObservation(
            hingePosture: .partiallyOpen,
            hingeAngleDegrees: 100,
            divisionRegion: FoldDivisionRegion(frame: shortCrease, isActive: true)
        )
        store.inputMode = .macKeyboard
        try await assertMountedShortKeyboardScrollsWithinPane(
            store: store,
            observation: shortObservation,
            windowFrame: CGRect(x: 0, y: 0, width: 340, height: 280),
            activeCrease: shortCrease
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

private extension FoldablePoseLayoutTests {
    func assertMountedWorkspaceHasNoOverlap(
        store: WorkspaceStore,
        observation: FoldObservation,
        windowFrame: CGRect,
        expectedVideoAboveCrease: CGRect? = nil,
        expectedVideoLeadingCrease: CGRect? = nil,
        expectedDisjointCrease: CGRect? = nil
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
            let safeBounds = CGRect(
                origin: .zero,
                size: CGSize(
                    width: windowFrame.width - safeInsets.left - safeInsets.right,
                    height: windowFrame.height - safeInsets.top - safeInsets.bottom
                )
            )
            let creaseExpectation: CreaseExpectation? = if let horizontalCrease = expectedVideoAboveCrease {
                .above(horizontalCrease)
            } else if let verticalCrease = expectedVideoLeadingCrease {
                .leading(verticalCrease)
            } else if let disjointCrease = expectedDisjointCrease {
                .disjoint(disjointCrease)
            } else {
                nil
            }
            assertRegionFramesSeparate(
                stripRect: measured.utilityStripFrame,
                videoRect: videoRect,
                trackpadRect: trackpadRect,
                safeBounds: safeBounds,
                creaseExpectation: creaseExpectation
            )
        }
    }

    enum CreaseExpectation {
        case above(CGRect)
        case leading(CGRect)
        case disjoint(CGRect)
    }

    func assertRegionFramesSeparate(
        stripRect: CGRect,
        videoRect: CGRect,
        trackpadRect: CGRect,
        safeBounds: CGRect,
        creaseExpectation: CreaseExpectation?
    ) {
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

        switch creaseExpectation {
        case let .above(horizontalCrease):
            #expect(videoRect.maxY <= horizontalCrease.minY + 1)
            #expect(stripRect.minY >= horizontalCrease.maxY - 1)
            #expect(trackpadRect.minY >= horizontalCrease.maxY - 1)
        case let .leading(verticalCrease):
            #expect(videoRect.maxX <= verticalCrease.minX + 1)
            #expect(stripRect.minX >= verticalCrease.maxX - 1)
            #expect(trackpadRect.minX >= verticalCrease.maxX - 1)
        case let .disjoint(disjointCrease):
            #expect(videoRect.intersects(disjointCrease) == false)
            #expect(stripRect.intersects(disjointCrease) == false)
            #expect(trackpadRect.intersects(disjointCrease) == false)
        case .none:
            break
        }
    }

    func assertMountedKeyboardFitsPane(
        store: WorkspaceStore,
        observation: FoldObservation,
        windowFrame: CGRect,
        activeCrease: CGRect
    ) async throws {
        let requiredKeys = ["123", "Space", "⏎", "←", "↓", "↑", "→"]
        try await TestWindowLease.withWindow(frame: windowFrame) { window in
            var measured = WorkspaceMeasuredFrames()
            var keyFrames: [String: CGRect] = [:]
            let root = WorkspaceRootView(
                store: store,
                foldObservationOverride: observation,
                onMeasuredFramesChange: { measured = $0 }
            )
            .onPreferenceChange(MacKeyboardKeyFramesKey.self) { keyFrames = $0 }
            let host = UIHostingController(rootView: root)
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return measured.controlsFrame.width > 10
                    && requiredKeys.allSatisfy { keyFrames[$0] != nil }
            }

            #expect(measured.utilityStripFrame.intersects(activeCrease) == false)
            #expect(measured.videoFrame.intersects(activeCrease) == false)
            #expect(measured.controlsFrame.intersects(activeCrease) == false)

            let frames = try requiredKeys.map { try #require(keyFrames[$0]) }
            for frame in frames {
                #expect(frame.width >= 20)
                #expect(frame.height >= 24)
                #expect(frame.minX >= -1)
                #expect(frame.maxX <= measured.controlsFrame.width + 1)
                #expect(frame.minY >= -1)
                #expect(frame.maxY <= measured.controlsFrame.height + 1)
            }
            for index in frames.indices {
                for other in frames.indices where other > index {
                    let lhs = frames[index].insetBy(dx: 0.5, dy: 0.5)
                    let rhs = frames[other].insetBy(dx: 0.5, dy: 0.5)
                    #expect(lhs.intersects(rhs) == false)
                }
            }
        }
    }

    func assertMountedShortKeyboardScrollsWithinPane(
        store: WorkspaceStore,
        observation: FoldObservation,
        windowFrame: CGRect,
        activeCrease: CGRect
    ) async throws {
        try await TestWindowLease.withWindow(frame: windowFrame) { window in
            var measured = WorkspaceMeasuredFrames()
            let root = WorkspaceRootView(
                store: store,
                foldObservationOverride: observation,
                onMeasuredFramesChange: { measured = $0 }
            )
            let host = UIHostingController(rootView: root)
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return measured.controlsFrame.width > 10
                    && Self.firstSubview(ofType: UIScrollView.self, in: window) != nil
            }

            #expect(measured.utilityStripFrame.intersects(activeCrease) == false)
            #expect(measured.videoFrame.intersects(activeCrease) == false)
            #expect(measured.controlsFrame.intersects(activeCrease) == false)
            let scrollView = try #require(Self.firstSubview(ofType: UIScrollView.self, in: window))
            let scrollRect = scrollView.convert(scrollView.bounds, to: window)
            #expect(scrollRect.intersects(activeCrease) == false)
            #expect(scrollRect.height <= measured.controlsFrame.height + 1)
        }
    }

    static func firstSubview<T: UIView>(ofType type: T.Type, in root: UIView) -> T? {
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

    func waitUntilMainActor(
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
