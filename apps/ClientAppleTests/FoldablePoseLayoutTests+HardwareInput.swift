import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

extension FoldablePoseLayoutTests {
    @Test("On iPad with a hardware keyboard or pointer, video fills the safe area even in compact width")
    func iPadWithHardwareInputFillsSafeAreaAndHidesDeck() {
        let iPadSize = CGSize(width: 1180, height: 820)
        let iPadKeyboard = FoldGeometrySnapshot(
            containerSize: iPadSize,
            hingePosture: .unavailable,
            hingeAngleDegrees: nil,
            divisionRegion: nil,
            isCompactWidth: false,
            isPad: true,
            hasHardwareInput: true
        )
        let fullLayout = FoldGeometryAdapter.computeLayout(for: iPadKeyboard)
        #expect(fullLayout.pose == .fullScreen)
        #expect(fullLayout.videoFrame == CGRect(origin: .zero, size: iPadSize))
        #expect(fullLayout.utilityStripFrame == .zero)
        #expect(fullLayout.controlsFrame == .zero)
        #expect(fullLayout.hasZeroOverlap)
        #expect(fullLayout.fitsInside(iPadSize))

        let compactIPadSize = CGSize(width: 320, height: 820)
        let compactIPad = FoldGeometrySnapshot(
            containerSize: compactIPadSize,
            observation: .unavailable,
            horizontalSizeClass: .compact,
            isPad: true,
            hasHardwareInput: true
        )
        let compactIPadLayout = FoldGeometryAdapter.computeLayout(for: compactIPad)
        #expect(compactIPadLayout.pose == .fullScreen)
        #expect(compactIPadLayout.videoFrame == CGRect(origin: .zero, size: compactIPadSize))
        #expect(compactIPadLayout.controlsFrame == .zero)
        #expect(compactIPadLayout.utilityStripFrame == .zero)

        let iPadTouchOnly = FoldGeometrySnapshot(
            containerSize: iPadSize,
            hingePosture: .unavailable,
            hingeAngleDegrees: nil,
            divisionRegion: nil,
            isCompactWidth: false,
            isPad: true,
            hasHardwareInput: false
        )
        let touchLayout = FoldGeometryAdapter.computeLayout(for: iPadTouchOnly)
        #expect(touchLayout.pose == .standard)
        #expect(touchLayout.controlsFrame.height > 0)
        #expect(touchLayout.utilityStripFrame.height > 0)

        let phoneWithKeyboard = FoldGeometrySnapshot(
            containerSize: CGSize(width: 390, height: 844),
            hingePosture: .unavailable,
            hingeAngleDegrees: nil,
            divisionRegion: nil,
            isCompactWidth: true,
            isPad: false,
            hasHardwareInput: true
        )
        let phoneLayout = FoldGeometryAdapter.computeLayout(for: phoneWithKeyboard)
        #expect(phoneLayout.pose == .standard)
        #expect(phoneLayout.controlsFrame.height > 0)
    }

    @Test(
        "Mounted iPad workspace with a hardware keyboard fills the safe area and keeps More on screen",
        arguments: [
            (CGSize(width: 1024, height: 768), UserInterfaceSizeClass.regular),
            (CGSize(width: 320, height: 768), UserInterfaceSizeClass.compact)
        ] as [(CGSize, UserInterfaceSizeClass)]
    )
    func mountedIPadWorkspaceWithHardwareKeyboardFillsSafeAreaAndKeepsMore(
        windowSize: CGSize,
        horizontalClass: UserInterfaceSizeClass
    ) async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
        let windowFrame = CGRect(origin: .zero, size: windowSize)

        try await TestWindowLease.withWindow(frame: windowFrame) { window in
            var measured = WorkspaceMeasuredFrames()
            let host = UIHostingController(
                rootView: WorkspaceRootView(
                    store: store,
                    isPadOverride: true,
                    hardwareInputOverride: true,
                    onMeasuredFramesChange: { measured = $0 }
                )
            )
            host.traitOverrides.horizontalSizeClass = horizontalClass == .compact ? .compact : .regular
            host.traitOverrides.verticalSizeClass = .regular
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return measured.videoFrame.width > 100 && measured.floatingBarFrame.width >= 30
            }

            #expect(abs(measured.videoFrame.width - windowFrame.width) <= 1)
            #expect(abs(measured.videoFrame.height - windowFrame.height) <= 1)
            #expect(Self.firstSubview(ofType: TrackpadControlUIView.self, in: window) == nil)
            #expect(measured.floatingBarFrame.width >= 30)
            #expect(measured.floatingBarFrame.height >= 30)
            #expect(windowFrame.insetBy(dx: -1, dy: -1).contains(measured.floatingBarFrame))
        }
    }

    @Test("iPad full-screen More menu exposes Show Keyboard and Hide Keyboard while hardware input stays connected")
    func iPadFullScreenMoreMenuTogglesOnScreenKeyboard() throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        store.inputMode = .trackpad
        var showsDeck = false
        let toggle: (Bool, Bool, Bool) -> DeckToggleAction? = { isPad, isFullScreen, hasHardwareInput in
            WorkspaceRootView.hardwareDeckToggle(
                isPad: isPad,
                isFullScreen: isFullScreen,
                hasHardwareInput: hasHardwareInput,
                store: store,
                onSetShowDeck: { showsDeck = $0 }
            )
        }

        let showAction = try #require(toggle(true, true, true))
        #expect(showAction.title == "Show Keyboard")
        showAction.perform()
        #expect(store.inputMode == .macKeyboard)
        #expect(showsDeck)

        let shownLayout = FoldGeometryAdapter.computeLayout(
            for: FoldGeometrySnapshot(
                containerSize: CGSize(width: 1180, height: 820),
                observation: .unavailable,
                horizontalSizeClass: .regular,
                isPad: true,
                hasHardwareInput: !showsDeck
            )
        )
        #expect(shownLayout.pose == .standard)
        #expect(shownLayout.controlsFrame.height > 0)

        let hideAction = try #require(toggle(true, false, true))
        #expect(hideAction.title == "Hide Keyboard")
        hideAction.perform()
        #expect(showsDeck == false)

        #expect(toggle(false, false, true) == nil)
        #expect(toggle(true, false, false) == nil)
    }
}
