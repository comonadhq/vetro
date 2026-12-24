import CoreGraphics
import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

extension FoldablePoseLayoutTests {
    @Test(
        "Mounted iPad workspace with a hardware keyboard fills the safe area and keeps the tool button",
        arguments: [
            (CGSize(width: 1024, height: 768), UserInterfaceSizeClass.regular),
            (CGSize(width: 320, height: 768), UserInterfaceSizeClass.compact)
        ] as [(CGSize, UserInterfaceSizeClass)]
    )
    func mountedIPadWorkspaceWithHardwareKeyboardFillsSafeAreaAndKeepsToolButton(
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
        store.hardwareInputChanged(isConnected: true)
        let windowFrame = CGRect(origin: .zero, size: windowSize)

        try await TestWindowLease.withWindow(frame: windowFrame) { window in
            var measured = WorkspaceMeasuredFrames()
            let host = UIHostingController(
                rootView: WorkspaceRootView(
                    store: store,
                    isPadOverride: true,
                    observesHardwareInput: false,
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
                return measured.videoFrame.width > 100 && measured.toolButtonFrame.width >= 30
            }

            #expect(abs(measured.videoFrame.width - windowFrame.width) <= 1)
            #expect(abs(measured.videoFrame.height - windowFrame.height) <= 1)
            #expect(Self.firstSubview(ofType: TrackpadControlUIView.self, in: window) == nil)
            #expect(measured.toolButtonFrame.width >= 30)
            #expect(measured.toolButtonFrame.height >= 30)
            #expect(windowFrame.insetBy(dx: -1, dy: -1).contains(measured.toolButtonFrame))
        }
    }

    @Test(
        "Mounted iPhone manual full-screen keeps direct touch and controls [control:workspace-manual-fullscreen]"
    )
    func mountedPhoneManualFullScreenHidesDeckAndKeepsDirectTouch() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        let windowFrame = CGRect(origin: .zero, size: CGSize(width: 390, height: 844))

        try await TestWindowLease.withWindow(frame: windowFrame) { window in
            var measured = WorkspaceMeasuredFrames()
            let host = UIHostingController(
                rootView: WorkspaceRootView(
                    store: store,
                    isPadOverride: false,
                    onMeasuredFramesChange: { measured = $0 }
                )
            )
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilMainActor {
                window.layoutIfNeeded()
                return measured.videoFrame.width > 100 && measured.toolButtonFrame.width >= 30
            }

            #expect(abs(measured.videoFrame.width - windowFrame.width) <= 1)
            #expect(abs(measured.videoFrame.height - windowFrame.height) <= 1)
            #expect(Self.firstSubview(ofType: TrackpadControlUIView.self, in: window) == nil)
            #expect(Self.firstSubview(ofType: IndirectPointerCaptureUIView.self, in: window) != nil)
            #expect(windowFrame.insetBy(dx: -1, dy: -1).contains(measured.toolButtonFrame))
        }
    }
}
