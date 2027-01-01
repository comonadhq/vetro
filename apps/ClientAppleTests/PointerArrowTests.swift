import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("The Arrow of the Phone in Touch", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct PointerArrowTests {
    private static let screen = CGSize(width: 320, height: 180)
    private static let split = ScreenSetup(model: .touch, view: .split, isKeyboardShown: false)

    @Test("With Touch, the arrow shows only while the trackpad or a mouse moves it [control:split-touch-arrow]")
    func arrowFollowsWhatMovesThePointer() async throws {
        let store = makeStore()
        store.activeConnectedHostPublicKeyHex = "studio"
        store.startScreen(isPad: true)
        store.applyScreenSetup(Self.split)
        try await withArrow(of: store) { isShown in
            let picture = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
            picture.frame = CGRect(origin: .zero, size: Self.screen)
            let touchTrackpad = {
                _ = store.trackpadEngine.touchesBegan(
                    [TrackpadTouchSample(id: 1, location: CGPoint(x: 40, y: 40))],
                    at: 1,
                    cursor: &store.cursorState
                )
            }

            #expect(await isShown(false), "at the start")
            touchTrackpad()
            #expect(await isShown(true), "a finger on the trackpad")
            picture.touchesBegan([SyntheticDirectTouch(location: CGPoint(x: 90, y: 90))], with: nil)
            #expect(await isShown(false), "a finger on the picture")
            touchTrackpad()
            picture.hoverChanged(.changed, at: CGPoint(x: 100, y: 90), isPencil: true)
            #expect(await isShown(false), "a Pencil above the picture")
            picture.hoverChanged(.changed, at: CGPoint(x: 120, y: 90), isPencil: false)
            #expect(await isShown(true), "a mouse")
            touchTrackpad()
            store.startScreen(isPad: true)
            #expect(await isShown(false), "a new Session")
            touchTrackpad()
            store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: false))
            #expect(await isShown(true), "Pointer")
            store.applyScreenSetup(Self.split)
            #expect(await isShown(false), "Touch again")
        }
    }

    @Test("In Full with keys, the trackpad shows the arrow and the picture hides it [control:full-keys-touch-arrow]")
    func arrowShowsInFullWithKeys() async throws {
        let store = makeStore()
        store.connectionState = .connected(
            hostName: "Studio Mac",
            displays: [DisplayDescriptor(id: 1, name: "Studio", width: 2560, height: 1600, scaleFactor: 2)],
            hostInputEnabled: true
        )
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: true))
        let screen = CGRect(x: 0, y: 0, width: 402, height: 874)
        try await TestWindowLease.withWindow(frame: screen) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(
                store: store,
                foldObservationOverride: .unavailable,
                isPadOverride: false,
                observesHardwareInput: false
            ))
            window.makeKeyAndVisible()
            @MainActor func shows(_ isShown: Bool, _ label: String) async throws {
                try await waitForClientCondition(label: label) {
                    window.layoutIfNeeded()
                    return hasArrow(window) == isShown
                }
            }
            _ = store.trackpadEngine.touchesBegan(
                [TrackpadTouchSample(id: 1, location: CGPoint(x: 40, y: 40))],
                at: 1,
                cursor: &store.cursorState
            )
            try await shows(true, "the arrow after the trackpad")
            store.pictureTouched()
            try await shows(false, "no arrow after the picture")
        }
    }

    private func withArrow(
        of store: WorkspaceStore,
        _ body: @MainActor (_ isShown: @MainActor (Bool) async -> Bool) async throws -> Void
    ) async throws {
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: Self.screen)) { window in
            let host = UIHostingController(rootView: WorkspaceVideoRegionView(
                store: store,
                hostName: "Studio Mac",
                isPrivacyLocked: false,
                showsPointer: true,
                uncoveredBand: nil,
                buttons: .null
            ).frame(width: Self.screen.width, height: Self.screen.height))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await body { expected in
                let deadline = ContinuousClock.now + .seconds(3)
                while hasArrow(window) != expected, ContinuousClock.now < deadline {
                    window.layoutIfNeeded()
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return hasArrow(window) == expected
            }
        }
    }

    private func hasArrow(_ view: UIView) -> Bool {
        view is PredictedCursorIndicatorUIView || view.subviews.contains(where: hasArrow)
    }

    private func makeStore() -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            networkPathMonitor: nil,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: nil)
        )
    }
}
