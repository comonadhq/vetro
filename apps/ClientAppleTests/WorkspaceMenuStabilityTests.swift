import CoreProtocol
import Foundation
import NetworkAdapters
import Observation
import os
import SwiftUI
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Workspace More Menu Stability", .serialized)
struct WorkspaceMenuStabilityTests {
    @Test("Identical Tailnet polls keep More stable [control:workspace-more-menu-stable-on-tailnet-poll]")
    func repeatedIdenticalTailnetPollsCauseZeroMenuInvalidationsWhileRefreshingStatus() async throws {
        let initialStatus = try signedInClientStatus()
        let selfNode = try #require(initialStatus.selfNode)
        let driver = RecordingTailnetNodeDriver(savedStatus: initialStatus)
        let store = try await makeConnectedStore(driver: driver)
        defer { Task { await store.disconnect(reason: "test complete") } }

        await store.receiveTailnetState(.running(selfNode))
        #expect(store.tailnetNodeState == .running(selfNode))
        #expect(store.tailnetStatus != nil)
        #expect(store.tailnetPageHosts.first?.pathWord == "Direct")

        let menu = makeMoreMenu(store: store)
        var invalidations = 0
        for poll in 1 ... 3 {
            if poll == 3 {
                try await driver.report(updatedActivePeerStatus(from: initialStatus))
            }
            invalidations += await countMenuInvalidations(menu: menu, store: store) {
                await store.receiveTailnetState(.running(selfNode))
            }
        }

        #expect(invalidations == 0)
        #expect(store.tailnetPageHosts.first?.pathWord == "Relay")

        let signOutInvalidations = await countMenuInvalidations(menu: menu, store: store) {
            await store.receiveTailnetState(.signedOut(.notSignedIn))
        }
        #expect(signOutInvalidations == 1)
    }

    @Test("Unrelated productivity updates skip More [control:workspace-more-menu-isolated-from-productivity]")
    func unrelatedProductivityMutationsCauseZeroMenuInvalidations() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let store = try await makeConnectedStore(driver: driver)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let menu = makeMoreMenu(store: store)
        let snapshot = try makeResourceSnapshot()
        let xcodeBundle = try FrontmostAppBundleID("com.apple.dt.Xcode")
        let safariBundle = try FrontmostAppBundleID("com.apple.Safari")

        let frontmostInvalidations = await countMenuInvalidations(menu: menu, store: store) {
            store.handleIncomingFrontmostApp(xcodeBundle)
            store.handleIncomingFrontmostApp(safariBundle)
        }
        let resourceInvalidations = await countMenuInvalidations(menu: menu, store: store) {
            store.handleIncomingResourceSnapshot(snapshot)
        }
        let audioStateInvalidations = await countMenuInvalidations(menu: menu, store: store) {
            store.handleIncomingAudioState(.streaming(codec: .opus, sampleRateHz: 48000, channelCount: 2))
            store.handleIncomingAudioState(.silent(.notRequested))
        }

        let transferID = FileTransferID(UUID())
        store.productivity.fileTransferProgress = .sending(
            transferID: transferID, fileName: "archive.zip", bytesSent: 1024, totalBytes: 4096
        )
        let fileProgressInvalidations = await countMenuInvalidations(menu: menu, store: store) {
            store.productivity.fileTransferProgress = .sending(
                transferID: transferID, fileName: "archive.zip", bytesSent: 2048, totalBytes: 4096
            )
        }

        store.productivity.dictationState = .listening(volatileText: "hello")
        let volatileDictationInvalidations = await countMenuInvalidations(menu: menu, store: store) {
            store.productivity.dictationState = .listening(volatileText: "hello world")
        }

        #expect(frontmostInvalidations == 0)
        #expect(resourceInvalidations == 0)
        #expect(audioStateInvalidations == 0)
        #expect(fileProgressInvalidations == 0)
        #expect(volatileDictationInvalidations == 0)

        #expect(await countMenuInvalidations(menu: menu, store: store) { store.toggleShortcutBar() } == 1)
        #expect(await countMenuInvalidations(menu: menu, store: store) { await store.setAudioEnabled(true) } == 1)
    }

    private func makeResourceSnapshot() throws -> HostResourceSnapshot {
        try HostResourceSnapshot(
            cpuUsagePermille: 420,
            memoryUsedBytes: 8_000_000_000,
            memoryAvailableBytes: 8_000_000_000,
            memoryTotalBytes: 16_000_000_000,
            diskAvailableBytes: 120_000_000_000,
            diskTotalBytes: 512_000_000_000,
            uptimeSeconds: 3600,
            battery: nil
        )
    }

    private func makeConnectedStore(driver: RecordingTailnetNodeDriver) async throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: ["ts://studio-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            stableNodeID: "nStudio1CNTRL"
        )
        try await hostStore.saveHost(host)

        let tailnet = makeTestClientTailnet(driver: driver)
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            clientTailnet: tailnet,
            tailnetSettings: settings,
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
        store.activeConnectedHostPublicKeyHex = host.publicKeyHex
        store.connectionState = .connected(hostName: host.hostName, displays: [display], hostInputEnabled: true)
        try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
        return store
    }

    private func makeMoreMenu(store: WorkspaceStore) -> DeckMoreMenuButton {
        DeckMoreMenuButton(
            actions: [.inputCheck, .connectionCheck, .signIn],
            store: store,
            buttonSize: DeckMetrics.barHeight,
            onOpenInputCheck: {},
            onOpenConnectionCheck: {},
            onHideDeck: {},
            performTailnetAction: { _ in },
            onOpenFileImporter: {}
        )
    }

    private func countMenuInvalidations(
        menu: DeckMoreMenuButton,
        store: WorkspaceStore,
        during mutation: () async -> Void
    ) async -> Int {
        let hits = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = menu.body
            _ = store.workspaceSignInAction
            _ = store.isShortcutBarVisible
        } onChange: {
            hits.withLock { $0 += 1 }
        }
        await mutation()
        return hits.withLock { $0 }
    }

    private func updatedActivePeerStatus(from base: TailnetNodeStatus) throws -> TailnetNodeStatus {
        TailnetNodeStatus(
            backendState: base.backendState,
            signInURL: base.signInURL,
            selfNode: base.selfNode,
            homeRelayRegion: base.homeRelayRegion,
            peers: base.peers.map { peer in
                TailnetPeerStatus(
                    stableNodeID: peer.stableNodeID,
                    hostName: peer.hostName,
                    dnsName: peer.dnsName,
                    pathInput: TailnetPeerPathInput(
                        isOnline: true,
                        currentAddress: nil,
                        peerRelayAddress: nil,
                        isActive: true
                    ),
                    lastPing: .reply(latency: .milliseconds(8))
                )
            }
        )
    }
}
