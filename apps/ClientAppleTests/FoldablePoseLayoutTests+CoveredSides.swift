import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

extension FoldablePoseLayoutTests {
    @Test("The six-row keyboard leaves room to click below the fold", arguments: [false, true])
    func compactDeck(shortcuts: Bool) throws {
        var form = Self.closedFoldable(view: .split, showsShortcutBar: shortcuts)
        let fold = CGRect(x: 0, y: 310, width: 382, height: 24)
        form.observation = FoldObservation(
            hingePosture: .partiallyOpen,
            hingeAngleDegrees: 110,
            divisionRegion: FoldDivisionRegion(frame: fold, isActive: true)
        )
        let layout = FoldGeometryAdapter.computeLayout(for: form)
        let pad = try #require(layout.trackpadFrame)
        let keys = try #require(layout.keyboard)
        let plan = KeyboardPlan(placement: keys, layer: .base, toolbar: .default)
        #expect(layout.hasZeroOverlap)
        #expect(pad.minY >= fold.maxY && pad.height >= (shortcuts ? 48 : 90))
        #expect(keys.arrangement == .block)
        #expect(plan.keys.allSatisfy { $0.frame.maxX <= 382 && $0.frame.height >= 28 })
        #expect((layout.shortcutBarFrame != nil) == shortcuts)
    }

    @Test("A shallow tabletop keeps the full keyboard and a trackpad clear of the fold")
    func shallowTabletop() throws {
        let crease = CGRect(x: 0, y: 324, width: 738, height: 18)
        let form = FoldGeometrySnapshot(
            containerSize: CGSize(width: 738, height: 669),
            safeArea: EdgeInsets(top: 30, leading: 0, bottom: 24, trailing: 0),
            observation: FoldObservation(
                hingePosture: .partiallyOpen,
                hingeAngleDegrees: 105,
                divisionRegion: FoldDivisionRegion(frame: crease, isActive: true)
            )
        )
        let layout = FoldGeometryAdapter.computeLayout(for: form)
        let keys = try #require(layout.keyboard)
        let pad = try #require(layout.trackpadFrame)
        #expect(keys.arrangement == .joined)
        #expect(keys.frame.height - keys.bottomInset >= 170)
        #expect(pad.height >= 90)
        #expect(pad.minY >= crease.maxY)
        #expect(layout.videoFrame.maxY <= crease.minY)
        #expect(layout.hasZeroOverlap)
    }

    @Test("A horizontal fold temporarily brings up the deck over a saved full-screen setup")
    func tabletopFromFullScreen() async throws {
        let store = ApprovalFixture.makeConnectedStore()
        let prior = ScreenSetup(model: .touch, view: .full, isKeyboardShown: false)
        store.applyScreenSetup(prior)
        let size = CGRect(x: 0, y: 0, width: 669, height: 951)
        let fold = CGRect(x: 0, y: 465, width: 669, height: 21)
        try await TestWindowLease.withWindow(frame: size) { window in
            @MainActor func view(angle: Double) -> WorkspaceRootView {
                WorkspaceRootView(
                    store: store,
                    foldObservationOverride: FoldObservation(
                        hingePosture: .partiallyOpen,
                        hingeAngleDegrees: angle,
                        divisionRegion: FoldDivisionRegion(frame: fold, isActive: true)
                    ),
                    isPadOverride: false
                )
            }
            let host = UIHostingController(rootView: view(angle: 90))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await waitUntilMainActor {
                Self.firstSubview(ofType: TrackpadControlUIView.self, in: window) != nil
            }
            #expect(store.screenSetup.view == .split)
            #expect(store.shownKeyboard == .mac)
            host.rootView = view(angle: 150)
            window.layoutIfNeeded()
            try await waitUntilMainActor { store.screenSetup == prior }
        }
    }

    @Test("Only an active horizontal phone hinge in the laptop range brings up the deck")
    func laptopRange() {
        let crease = CGRect(x: 0, y: 465, width: 669, height: 21)
        func matches(
            _ degrees: Double?,
            _ frame: CGRect,
            active: Bool = true,
            pad: Bool = false,
            posture: DeviceHingePosture = .partiallyOpen
        ) -> Bool {
            FoldGeometrySnapshot(
                containerSize: CGSize(width: 669, height: 951),
                observation: FoldObservation(
                    hingePosture: posture,
                    hingeAngleDegrees: degrees,
                    divisionRegion: FoldDivisionRegion(frame: frame, isActive: active)
                ),
                isPad: pad
            ).opensTabletopDeck
        }
        #expect(matches(90, crease))
        #expect(matches(120, crease))
        for degrees in [90.0, 120.0] {
            let radians = Float(degrees * .pi / 180)
            #expect(matches(Angle.radians(Double(radians)).degrees, crease))
        }
        #expect(!matches(89, crease))
        #expect(!matches(121, crease))
        #expect(!matches(nil, crease))
        #expect(!matches(.nan, crease))
        #expect(!matches(110, crease, active: false))
        #expect(!matches(110, crease, pad: true))
        #expect(!matches(110, crease, posture: .fullyOpen))
        #expect(!matches(110, crease.offsetBy(dx: 0, dy: 1000)))
        #expect(!matches(110, CGRect(x: 320, y: 0, width: 12, height: 951)))
    }

    @Test("The laptop deck yields to hardware and keeps manual input choices")
    func laptopChoices() {
        let store = ApprovalFixture.makeConnectedStore()
        let prior = ScreenSetup(model: .touch, view: .full, isKeyboardShown: false, keyboard: .phone)
        store.applyScreenSetup(prior)
        store.setTabletopDeck(true)
        store.hardwareInputChanged(isConnected: true)
        #expect(store.shownKeyboard == nil)
        store.setTabletopDeck(true)
        store.hardwareInputChanged(isConnected: false)
        #expect(store.screenSetup == prior)
        store.setTabletopDeck(true)
        store.selectScreenTool(.pointer)
        store.setTabletopDeck(false)
        #expect(store.screenSetup == prior.selecting(.pointer))
        store.setTabletopDeck(true)
        store.selectScreenTool(.keyboard)
        store.setTabletopDeck(false)
        #expect(store.screenSetup.view == .full)
        #expect(!store.screenSetup.isKeyboardShown)
    }

    private static let closedFoldable = CGSize(width: 466, height: 678)

    private static func closedFoldable(view: ScreenView, showsShortcutBar: Bool = false) -> FoldGeometrySnapshot {
        FoldGeometrySnapshot(
            containerSize: closedFoldable,
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            view: view,
            showsShortcutBar: showsShortcutBar
        )
    }

    @Test(
        "No Mac key is in the covered side of a closed foldable [control:mac-keys-covered-side]",
        arguments: ScreenView.allCases, [true, false]
    )
    func macKeysLeaveTheCoveredSide(view: ScreenView, showsShortcutBar: Bool) throws {
        let snapshot = Self.closedFoldable(view: view, showsShortcutBar: showsShortcutBar)
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        let plan = try KeyboardPlan(placement: #require(layout.keyboard), layer: .base, toolbar: .default)
        #expect(plan.keys.count > 30)
        #expect(plan.keys.allSatisfy { $0.frame.width >= 33 && $0.frame.minX >= 0 && $0.frame.maxX <= 466 - 84 })
        #expect((layout.shortcutBarFrame != nil) == showsShortcutBar)
        if let bar = layout.shortcutBarFrame {
            #expect(snapshot.coveredSides(of: bar) == EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84))
        }
    }

    @Test("A banner ends before the covered side and starts below the top edge [control:banner-covered-side]")
    func bannerLeavesTheCoveredSide() {
        let split = Self.closedFoldable(view: .split)
        let picture = FoldGeometryAdapter.computeLayout(for: split).videoFrame
        let area = FoldGeometryAdapter.bannerArea(
            in: FoldGeometryAdapter.computeLayout(for: split),
            snapshot: split,
            hasSwapButton: false
        )
        #expect(area == CGRect(x: 0, y: picture.minY, width: 466 - 84, height: picture.height))

        let landscape = FoldGeometrySnapshot(
            containerSize: CGSize(width: 874, height: 402),
            safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
            view: .full
        )
        let layout = FoldGeometryAdapter.computeLayout(for: landscape)
        #expect(FoldGeometryAdapter.bannerArea(in: layout, snapshot: landscape, hasSwapButton: false)
            == CGRect(x: 62, y: 8, width: 750, height: 133))
    }

    @Test("Open like a laptop, the Shortcut Bar stays with no trackpad [control:phone-keyboard-laptop-bar]")
    func laptopKeepsTheShortcutBar() throws {
        let snapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 669, height: 951),
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
            observation: FoldObservation(
                hingePosture: .partiallyOpen,
                hingeAngleDegrees: 120,
                divisionRegion: FoldDivisionRegion(frame: CGRect(x: 0, y: 465, width: 669, height: 21), isActive: true)
            ),
            isKeyboardShown: false,
            showsShortcutBar: true,
            phoneKeyboardHeight: 335
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        guard case .tabletop = layout.pose else {
            Issue.record("Expected the picture above the keys")
            return
        }
        let keyboard = try #require(layout.keyboard)
        #expect(layout.trackpadFrame == nil)
        #expect(layout.shortcutBarFrame == CGRect(x: 0, y: keyboard.frame.minY - 48, width: 669, height: 48))
        #expect(FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot).y < 465)
    }
}
