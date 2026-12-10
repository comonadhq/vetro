import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("Workspace Three-Zone Layout", .serialized)
struct WorkspaceThreeZoneLayoutTests {
    @Test("Deck bar centers Dictation and overflows narrowly [control:workspace-three-zone-deck-bar]")
    func deckBarCentersDictationAndOverflowsOnNarrowPanes() {
        for width in [CGFloat(355), CGFloat(373), CGFloat(420), DeckBar.roomyWidth] {
            let bar = deckBarItems(for: DeckContext(pose: .portrait, width: width, offersSignIn: false))
            #expect(bar.center == [.action(.dictation)], "center at \(width) pt")
            #expect(bar.leading.contains(.action(.inputSwitch)))
            #expect(bar.leading.contains(.action(.zoom)))
            #expect(bar.trailing.contains(.action(.displayFocus)))
            #expect(bar.trailing.contains(.action(.hideDeck)))
            #expect(bar.trailing.last == .more)
            #expect(!bar.more.contains(.dictation))
        }

        for width in [CGFloat(308), CGFloat(178), CGFloat(153)] {
            let bar = deckBarItems(for: DeckContext(pose: .portrait, width: width, offersSignIn: false))
            #expect(bar.center.isEmpty, "center should overflow at \(width) pt")
            #expect(bar.more.contains(.dictation), "dictation should move to More at \(width) pt")
        }
    }

    @Test("Top strip fits widths, disconnects, gates Mac menu [control:workspace-top-strip-and-mac-menu]")
    func topStripFitsAllWidthsDisconnectsImmediatelyAndGatesMacMenu() async {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
        store.connectionState = .connected(
            hostName: "Studio Mac Pro Desktop",
            displays: [display],
            hostInputEnabled: true
        )

        for width in [CGFloat(153), CGFloat(178), CGFloat(308), CGFloat(373), DeckBar.roomyWidth] {
            let strip = WorkspaceTopStripView(
                store: store,
                hostName: "Studio Mac Pro Desktop",
                route: .localNetwork(host: "192.168.1.24", port: 47800),
                badge: .readOnly,
                height: 36,
                onOpenConnectionCheck: {},
                onReadOnlyTap: {}
            )
            let fitting = UIHostingController(rootView: strip)
                .sizeThatFits(in: CGSize(width: width, height: 36))
            #expect(fitting.width <= width + 0.5, "top strip at \(width) pt needed \(fitting.width) pt")
        }

        #expect(
            WorkspaceMacMenuItem.items(canControlHostPower: true, canControlHostCare: true)
                == [.macResources, .lockMac, .sleepMac, .clearCaches, .removeApp]
        )
        #expect(
            WorkspaceMacMenuItem.items(canControlHostPower: false, canControlHostCare: false)
                == [.macResources]
        )

        #expect(store.connectionState.isConnected)
        await WorkspaceTopStripActions.disconnectImmediately(store: store)
        #expect(store.connectionState == .disconnected)
        #expect(!store.isSleepConfirmationPresented)
    }

    @Test("Split and full-screen More menus stay compact [control:workspace-compact-more-menu]")
    func splitAndFullScreenMoreMenusStayCompactWithoutDuplicates() {
        let portraitBar = deckBarItems(for: DeckContext(pose: .portrait, width: 373, offersSignIn: true))
        let splitLayout = WorkspaceMoreMenuLayout.build(
            for: WorkspaceMoreMenuContext(
                mode: .split,
                overflowActions: portraitBar.more,
                hasFileImporter: true,
                fileTransferMode: .send,
                canControlHostPower: true,
                canControlHostCare: true
            )
        )
        #expect(splitLayout.topLevelRowCount == 6)
        #expect(splitLayout.overflowBarActions.isEmpty)
        #expect(splitLayout.quickTools == [.audio, .shortcutBar, .sendClipboard, .clipboardSync, .fileTransfer])
        #expect(splitLayout.macItems.isEmpty)
        #expect(
            splitLayout.diagnosticsItems
                == [.touchGestures, .customizeToolbar, .inputCheck, .connectionCheck, .signIn]
        )

        let foldBar = deckBarItems(for: DeckContext(pose: .portrait, width: 178, offersSignIn: false))
        let foldLayout = WorkspaceMoreMenuLayout.build(
            for: WorkspaceMoreMenuContext(
                mode: .split,
                overflowActions: foldBar.more,
                hasFileImporter: true,
                fileTransferMode: .send,
                canControlHostPower: true,
                canControlHostCare: true
            )
        )
        #expect(foldLayout.overflowBarActions == [.inputSwitch, .dictation, .displayFocus, .hideDeck])
        #expect(!foldLayout.quickTools.contains(.dictation))
        #expect(foldLayout.diagnosticsItems == [.touchGestures, .customizeToolbar, .inputCheck, .connectionCheck])

        let roomyBar = deckBarItems(for: DeckContext(pose: .iPad, width: 1024, offersSignIn: true))
        let roomyLayout = WorkspaceMoreMenuLayout.build(
            for: WorkspaceMoreMenuContext(
                mode: .split,
                overflowActions: roomyBar.more,
                hasFileImporter: true,
                fileTransferMode: .send,
                canControlHostPower: true,
                canControlHostCare: true
            )
        )
        #expect(roomyLayout.overflowBarActions.isEmpty)
        #expect(roomyLayout.diagnosticsItems == [.touchGestures, .customizeToolbar])
    }

    @Test("Full-screen More menu groups Display, tools, Mac, and Diagnostics cleanly")
    func fullScreenMoreMenuIncludesMacAndDiagnosticsSubmenus() {
        let fullScreenLayout = WorkspaceMoreMenuLayout.build(
            for: WorkspaceMoreMenuContext(
                mode: .fullScreen,
                overflowActions: [.displayFocus, .inputCheck, .connectionCheck, .signIn],
                hasFileImporter: true,
                fileTransferMode: .send,
                canControlHostPower: true,
                canControlHostCare: true
            )
        )
        #expect(fullScreenLayout.overflowBarActions == [.displayFocus])
        #expect(fullScreenLayout.quickTools == [.audio, .dictation, .sendClipboard, .clipboardSync, .fileTransfer])
        #expect(fullScreenLayout.macItems == [.macResources, .lockMac, .sleepMac, .clearCaches, .removeApp])
        #expect(
            fullScreenLayout.diagnosticsItems
                == [.touchGestures, .customizeToolbar, .inputCheck, .connectionCheck, .signIn]
        )
        #expect(fullScreenLayout.topLevelRowCount == 8)

        let viewOnlyFullScreen = WorkspaceMoreMenuLayout.build(
            for: WorkspaceMoreMenuContext(
                mode: .fullScreen,
                overflowActions: [.displayFocus, .inputCheck, .connectionCheck],
                hasFileImporter: true,
                fileTransferMode: .send,
                canControlHostPower: false,
                canControlHostCare: false
            )
        )
        #expect(viewOnlyFullScreen.macItems == [.macResources])
    }

    @Test("Full-screen bar centers status pill on portrait iPhone without overlapping side controls")
    func fullScreenBarCentersStatusPillOnPortraitIPhone() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
        store.connectionState = .connected(
            hostName: "Studio Mac",
            displays: [display],
            hostInputEnabled: true
        )
        store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852)) { window in
            var measured = WorkspaceMeasuredFrames()
            let root = WorkspaceRootView(
                store: store,
                foldObservationOverride: .unavailable,
                deckVisibilityOverride: .hidden,
                onMeasuredFramesChange: { measured = $0 }
            )
            let host = UIHostingController(rootView: root)
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitForLayout {
                window.layoutIfNeeded()
                return measured.floatingBarFrame.width > 100 && measured.fullScreenStatusPillFrame.width > 40
            }

            let pill = measured.fullScreenStatusPillFrame
            #expect(
                abs(pill.midX - window.bounds.midX) <= 2.0,
                "pill midX \(pill.midX) vs center \(window.bounds.midX)"
            )
            #expect(pill.minX >= 12 + 36)
            #expect(pill.maxX <= window.bounds.width - 12 - 120)
        }
    }

    @Test("Connected status banners clear top controls in Split and Full-Screen modes")
    func connectedStatusBannersClearTopControlsInSplitAndFullScreen() async throws {
        let store = makeConnectedWorkspaceStore()
        store.productivity.dictationState = .listening(volatileText: "Testing dictation")

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852)) { window in
            let splitMeasured = try await measureWorkspace(
                store: store,
                foldObservation: .unavailable,
                deckVisibility: nil,
                in: window
            ) { frames in
                frames.utilityStripFrame.height > 20 && frames.statusBannerFrame.height > 20
            }
            #expect(splitMeasured.statusBannerFrame.minY >= splitMeasured.utilityStripFrame.maxY)

            store.productivity.dictationState = .idle
            store.productivity.fileTransferProgress = .sending(
                transferID: FileTransferID(UUID()),
                fileName: "report.pdf",
                bytesSent: 512,
                totalBytes: 2048
            )
            let fullMeasured = try await measureWorkspace(
                store: store,
                foldObservation: .unavailable,
                deckVisibility: .hidden,
                in: window
            ) { frames in
                frames.floatingBarFrame.height > 20 && frames.statusBannerFrame.height > 20
            }
            #expect(fullMeasured.statusBannerFrame.minY >= fullMeasured.floatingBarFrame.maxY)
        }
    }

    @Test("Vertical split status banner stays inside video pane clear of crease and deck controls")
    func verticalSplitStatusBannerStaysInsideVideoPaneClearOfCreaseAndControls() async throws {
        let store = makeConnectedWorkspaceStore()
        store.productivity.dictationState = .listening(volatileText: "Vertical split")
        let crease = CGRect(x: 338, y: 0, width: 24, height: 420)
        let observation = FoldObservation(
            hingePosture: .fullyOpen,
            hingeAngleDegrees: 180,
            divisionRegion: FoldDivisionRegion(frame: crease, isActive: true)
        )

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 700, height: 420)) { window in
            let measured = try await measureWorkspace(
                store: store,
                foldObservation: observation,
                deckVisibility: nil,
                in: window
            ) { frames in
                frames.videoFrame.width > 100
                    && frames.controlsFrame.width > 100
                    && frames.statusBannerFrame.height > 20
            }

            let banner = measured.statusBannerFrame
            #expect(!banner.intersects(crease), "banner \(banner) overlaps crease \(crease)")
            #expect(!banner.intersects(measured.utilityStripFrame), "banner \(banner) overlaps strip")
            #expect(!banner.intersects(measured.controlsFrame), "banner \(banner) overlaps controls")
            #expect(banner.minX >= measured.videoFrame.minX - 0.5)
            #expect(banner.maxX <= measured.videoFrame.maxX + 0.5)
        }
    }

    private func makeConnectedWorkspaceStore() -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
        store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
        return store
    }

    private func measureWorkspace(
        store: WorkspaceStore,
        foldObservation: FoldObservation,
        deckVisibility: WorkspaceDeckVisibility?,
        in window: UIWindow,
        ready: (WorkspaceMeasuredFrames) -> Bool
    ) async throws -> WorkspaceMeasuredFrames {
        var measured = WorkspaceMeasuredFrames()
        let host = UIHostingController(
            rootView: WorkspaceRootView(
                store: store,
                foldObservationOverride: foldObservation,
                deckVisibilityOverride: deckVisibility,
                onMeasuredFramesChange: { measured = $0 }
            )
        )
        host.safeAreaRegions = []
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        try await waitForLayout {
            window.layoutIfNeeded()
            return ready(measured)
        }
        return measured
    }

    private func waitForLayout(
        timeoutSeconds: Double = 2.0,
        condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(condition(), "Condition not satisfied before timeout")
    }
}
