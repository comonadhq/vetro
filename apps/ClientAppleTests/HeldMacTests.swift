import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("A lost connection keeps the place", .timeLimit(.minutes(1)))
struct HeldMacTests {
    nonisolated static let connections: [ClientConnectionState] = [
        .disconnected,
        .pairing(provisionalSAS: nil),
        .connecting(hostName: "Studio Mac"),
        .reconnecting(hostName: "Studio Mac"),
        .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true),
        .failed("The connection failed. Check the network, then try again.")
    ]

    nonisolated static let failovers: [FailoverStatus] = [
        .idle,
        .reconnecting(hostName: "Studio Mac", activeRoute: nil, cycle: 1, maxCycles: 5),
        .reconnectingAfterHostUpdate(hostName: "Studio Mac", targetVersion: nil, cycle: 1, maxCycles: 10),
        .waitingForNetwork(hostName: "Studio Mac"),
        .exhausted
    ]

    @Test("Each state of a connection has one page [control:session-page-table]", arguments: connections, failovers)
    func eachStateHasOnePage(connection: ClientConnectionState, failover: FailoverStatus) {
        func page(isHeld: Bool, isLocked: Bool) -> SessionPage {
            SessionPage(connection: connection, failover: failover, isHeld: isHeld, isLocked: isLocked)
        }
        let isOpen = connection.isConnected
        let canHold = (connection == .disconnected || connection.isReconnecting) && failover != .exhausted

        #expect(page(isHeld: false, isLocked: false) == (isOpen ? .workspace : .macs))
        #expect(page(isHeld: true, isLocked: false) == (isOpen ? .arriving : canHold ? .held : .macs))
        #expect(page(isHeld: false, isLocked: true) == (isOpen ? .workspace : .locked))
        #expect(page(isHeld: true, isLocked: true) == (isOpen ? .workspace : .locked))
    }

    @Test("The place stays while the old connection closes and while Vetro tries again [control:held-place-gap]")
    func placeStaysThroughTheGap() async throws {
        let (closing, tries) = (FailoverStepGate(), FailoverStepGate())
        let harness = try await SessionEndHarness.make(maxCycles: 3, closeGate: closing, betweenTries: tries)
        harness.probeFailure.set(.requestTimedOut)
        #expect(harness.store.sessionPage == .workspace)

        await harness.transport.triggerDrop()
        await closing.waitUntilEntered()
        #expect(harness.store.connectionState == .disconnected && harness.store.failoverStatus == .idle)
        #expect(harness.store.sessionPage == .held)
        #expect(harness.store.activityStatus == .reconnecting)

        await closing.release()
        await tries.waitUntilEntered()
        #expect(harness.store.connectionState.isReconnecting)
        #expect(harness.store.sessionPage == .held)

        harness.probeFailure.set(nil)
        await tries.release()
        try await waitUntilFailoverCondition { harness.store.sessionPage == .workspace }
        #expect(harness.store.heldPlace == nil)
        await harness.disconnect()
    }

    @Test("The place stays with no network and returns with it [control:held-place-offline]")
    func placeStaysWithNoNetwork() async throws {
        let harness = try await SessionEndHarness.make()
        await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        try await waitUntilFailoverCondition { harness.store.failoverStatus.isWaitingForNetwork }
        #expect(harness.store.sessionPage == .held)
        #expect(harness.store.activityStatus == .reconnecting)

        await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await waitUntilFailoverCondition { harness.store.sessionPage == .workspace }
        await harness.disconnect()
    }

    enum End: CaseIterable, Sendable {
        case noAnswer, refusal, endSession, showMacs, appLock, macRemoved, dismissed
    }

    @Test("Each end of the tries deletes the place [control:held-place-ends]", arguments: End.allCases)
    func eachEndDeletesThePlace(end: End) async throws {
        let tries = FailoverStepGate()
        let harness = try await SessionEndHarness.make(maxCycles: 2, betweenTries: tries)
        let store = harness.store
        harness.lock.enableLock()
        harness.probeFailure.set(.requestTimedOut)
        await harness.transport.triggerDrop()
        await tries.waitUntilEntered()
        try #require(store.sessionPage == .held)

        switch end {
        case .noAnswer:
            await tries.release()
        case .refusal:
            harness.probeFailure.set(.hostBusy)
            await tries.release()
        case .endSession:
            await store.disconnect(reason: "test")
        case .showMacs:
            store.releasePlace()
            #expect(store.failoverStatus.isReconnecting)
            #expect(store.notices(onPageOf: nil) == [.reconnection])
        case .appLock:
            _ = store.applyScenePhaseChangeSynchronously(.background, targetWindows: [])
        case .macRemoved:
            await store.removeHost(harness.host)
        case .dismissed:
            store.stopReconnecting()
        }

        try await waitUntilFailoverCondition { store.heldPlace == nil }
        #expect(store.sessionPage == (end == .appLock ? .locked : .macs))
        await tries.release()
        await harness.disconnect()
    }

    @Test("A problem of a widget or a link shows on the list [control:held-place-message]")
    func problemShowsOnTheList() async throws {
        let tries = FailoverStepGate()
        let harness = try await SessionEndHarness.make(betweenTries: tries)
        harness.probeFailure.set(.requestTimedOut)
        await harness.transport.triggerDrop()
        await tries.waitUntilEntered()
        harness.store.lastErrorMessage = "This group does not exist now. Choose another group."
        #expect(harness.store.sessionPage == .macs)
        harness.store.lastErrorMessage = nil
        #expect(harness.store.sessionPage == .held)
        await tries.release()
        await harness.disconnect()
    }

    struct Level {
        let cover: CoverStrength
        let zoom: CGFloat
        let columns: Int?
    }

    nonisolated static let levels = [
        Level(cover: .soft, zoom: 1, columns: 24),
        Level(cover: .soft, zoom: 3, columns: 8),
        Level(cover: .strong, zoom: 1, columns: 8),
        Level(cover: .plain, zoom: 1, columns: nil)
    ]

    @Test("The held picture has the cells of the privacy level [control:held-picture-cells]", arguments: levels)
    func heldPictureFollowsTheLevel(level: Level) async throws {
        let harness = try await SessionEndHarness.make(closeGate: FailoverStepGate())
        let store = harness.store
        store.privacy.cover = level.cover
        store.cursorState.setZoomScale(level.zoom)
        try await withPrivacyWindow { window in
            window.rootViewController?.view.backgroundColor = .orange
            try await Task.sleep(for: .milliseconds(100))
            store.holdPlace(of: harness.host, reconnects: true)
            let place = try #require(store.heldPlace)
            #expect(place.frost?.cells.columns == level.columns)
            if let color = place.frost?.cells.colors.first {
                #expect(color.x > 0.8 && color.y > 0.4 && color.z < 0.3, "The cells are not orange: \(color)")
            }
        }
    }

    @Test("Reduce Transparency holds a plain page, and an open cover gives its own cells [control:held-picture-plain]")
    func plainPageForAccessibility() async throws {
        try await withPrivacyWindow { window in
            try await Task.sleep(for: .milliseconds(100))
            let plain = WindowPrivacyCoverCoordinator(hidesShapes: { true })
            #expect(plain.frostOfTheScreen(cells: 24, picture: nil, in: [window]) == nil)
            let covered = WindowPrivacyCoverCoordinator(hidesShapes: { false })
            covered.installCoversSynchronously(in: [window], cells: 8)
            let cover = try #require(covered.frost)
            #expect(covered.frostOfTheScreen(cells: 24, picture: nil, in: [window]) == cover)
        }
    }

    @Test("The background deletes the held picture and keeps the place [control:held-picture-background]")
    func backgroundDeletesThePicture() async throws {
        let tries = FailoverStepGate()
        let harness = try await SessionEndHarness.make(betweenTries: tries)
        harness.probeFailure.set(.requestTimedOut)
        try await withPrivacyWindow { window in
            try await Task.sleep(for: .milliseconds(100))
            await harness.transport.triggerDrop()
            await tries.waitUntilEntered()
            #expect(harness.store.heldPlace?.frost != nil)
            _ = harness.store.applyScenePhaseChangeSynchronously(.background, targetWindows: [window])
            #expect(window.subviews.last is PrivacyCoverView)
            #expect(harness.store.heldPlace != nil && harness.store.heldPlace?.frost == nil)
        }
        await tries.release()
        await harness.disconnect()
    }

    @Test("A drop behind App Lock holds nothing [control:held-place-locked]")
    func lockedDropHoldsNothing() async throws {
        let harness = try await SessionEndHarness.make()
        harness.lock.enableLock()
        _ = harness.store.applyScenePhaseChangeSynchronously(.background, targetWindows: [])
        harness.store.holdPlace(of: harness.host, reconnects: true)
        #expect(harness.store.heldPlace == nil)
        #expect(harness.store.sessionPage != .held)
        await harness.disconnect()
    }

    @Test("The blur waits for the first picture, for 2 seconds at most [control:held-arrival]")
    func blurWaitsForTheFirstPicture() async throws {
        let sink = DisplayFocusTestSink()
        let doubles = SessionPhoneDoubles(videoRenderer: HardwareVideoRenderer(sink: sink))
        let phone = try await SessionPhone.start(reconnects: true, doubles: doubles)
        let store = phone.store
        store.openMac(phone.studio)
        try await phone.wait("the first picture") { store.videoRenderer.presentedSurfaceRevision != nil }
        store.cursorState.setZoomScale(2)
        let setup = store.screenSetup
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)
        let frames = try TestVideoEncoderHelper.makeWelcomeAndInitialSurfaceFrames(hostName: "Mac", display: display)
        phone.shelf.answerNext(with: Array(frames.prefix(1)))

        await phone.shelf.last?.simulateDrop()
        try await phone.wait("the new Session with no picture") { store.sessionPage == .arriving }
        let start = ContinuousClock.now
        #expect(!store.canUseOnScreenKeys)
        try await phone.wait("the end of the blur") { store.sessionPage == .workspace }
        #expect(start.duration(to: .now) <= HeldPlace.longestArrival + .seconds(1))
        #expect(store.screenSetup == setup && store.cursorState.zoomScale == 2)
        await phone.stop()
    }

    @Test("The card names the ways, and after 10 seconds that the windows stay open [control:held-words]")
    func cardNamesTheWays() {
        func line(_ ways: [MacWay], _ status: FailoverStatus = .idle, isLong: Bool = false) -> String {
            let place = HeldPlace(macName: "Studio Mac", publicKeyHex: "a", ways: ways)
            return String(localized: place.words(for: status, isLong: isLong).line)
        }
        let place = HeldPlace(macName: "Studio Mac", publicKeyHex: "a", ways: [.wifi])
        #expect(String(localized: place.words(for: .idle, isLong: false).title) == "Finding Studio Mac again…")
        #expect(line([.wifi]) == "Trying Wi-Fi…")
        #expect(line([.wifi, .tailscale]) == "Trying Wi-Fi and Tailscale…")
        #expect(line([]) == "Still looking. Your windows on the Mac stay open.")
        #expect(line([.wifi], isLong: true) == "Still looking. Your windows on the Mac stay open.")
        #expect(line([.wifi], .waitingForNetwork(hostName: "Studio Mac"), isLong: true)
            == "Vetro connects to Studio Mac again when the network returns.")
        #expect(line([.wifi], .reconnectingAfterHostUpdate(
            hostName: "Studio Mac", targetVersion: nil, cycle: 1, maxCycles: 10
        )) == "Vetro restarts on the Mac. This can take a minute.")
    }

    @Test("The card of the list counts no tries [control:reconnect-no-countdown]", arguments: failovers)
    func listCountsNoTries(status: FailoverStatus) {
        let text = String(localized: status.titleText) + " " + String(localized: status.detailText)
        #expect(!text.contains("Attempt") && !text.contains("attempt") && !text.contains("of 5"))
        #expect(status.tries.map(\.maxCycles) == (status.isReconnecting ? (status == Self.failovers[1] ? 5 : 10) : nil))
    }

    @Test("The held page shows its words whole, also at the largest text [control:held-largest-text]", arguments: [
        DynamicTypeSize.large, .accessibility5
    ])
    func heldPageShowsItsWords(textSize: DynamicTypeSize) async throws {
        let store = try await privacyStore(with: privacyLock(isOn: false))
        let place = HeldPlace(macName: "Studio Mac", publicKeyHex: "a", ways: [.wifi, .tailscale])
        let page = HeldMacView(store: store, place: place, isCovered: false, showsCard: true)
            .environment(\.dynamicTypeSize, textSize)
        let text = try await recognizeRenderedLines(in: page, size: CGSize(width: 390, height: 1100))
            .map(\.text).joined(separator: " ")
        for part in ["Finding Studio Mac again", "Trying Wi-Fi and Tailscale", "Show My Macs"] {
            #expect(text.contains(part), "\(part) is missing in: \(text)")
        }
    }
}
