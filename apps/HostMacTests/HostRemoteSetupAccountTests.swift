import CryptoKit
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters
@testable import VetroHost

extension HostRemoteSetupTests {
    @Test("After a restart, Renew shows for an expired key with a waiting URL and opens it with no logout or reset")
    func renewOpensTheWaitingSignInURLOnTheSameState() async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/9z8y7x"))
        let stateDirectory = FileManager.default.temporaryDirectory
            .appending(path: "vetro-host-renew-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: false)
        let stateFile = stateDirectory.appending(path: "vetro-node.state")
        try Data("VTS1 sealed".utf8).write(to: stateFile)
        let opened = Mutex<[URL]>([])
        let driver = HostFakeTailnetDriver(status: .success(TailnetNodeStatus(
            backendState: .needsLogin,
            signInURL: signInURL,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        )))
        let controller = try makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver, stateDirectory: stateDirectory),
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true),
            remoteSetupClock: HostManualClock(),
            openURL: { url in opened.withLock { $0.append(url) } }
        )
        await controller.remoteSetupDidOpen()

        controller.applyTailnetNodeState(.awaitingLogin(signInURL, reason: .notSignedIn))
        let offered = controller.remoteSetupStep
        let openedBeforeRenew = opened.withLock { $0 }
        await controller.performRemoteSetupAction(.renew)

        #expect(offered == RemoteSetupStep(line: "Sign-in expired", action: .renew, showsProgress: false))
        #expect(openedBeforeRenew.isEmpty)
        #expect(opened.withLock { $0 } == [signInURL])
        #expect(await driver.calls.contains(.logout) == false)
        #expect(FileManager.default.fileExists(atPath: stateFile.path(percentEncoded: false)))
        await controller.remoteSetupDidClose()
        await controller.stopHosting()
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test(
        "A sign-in ask ends with its attempt, so a later expired-key URL does not open by itself",
        arguments: [
            EndedSignInAskRow(
                testDescription: "Retry reaches Running from the stored sign-in",
                backendState: .running,
                actions: [.retry],
                reachesRunning: true
            ),
            EndedSignInAskRow(
                testDescription: "Cancel ends a Renew before its URL comes",
                backendState: .starting,
                actions: [.renew, .cancel],
                reachesRunning: false
            )
        ]
    )
    func endedSignInAskOpensNoExpiredKeyURL(row: EndedSignInAskRow) async throws {
        let expiredKeyURL = try #require(URL(string: "https://login.tailscale.com/a/5e4d3c"))
        let opened = Mutex<[URL]>([])
        let driver = try HostFakeTailnetDriver(status: .success(TailnetNodeStatus(
            backendState: row.backendState,
            signInURL: nil,
            selfNode: makeTailnetSelf(),
            homeRelayRegion: nil,
            peers: []
        )))
        let controller = try makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver),
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true),
            remoteSetupClock: HostManualClock(),
            openURL: { url in opened.withLock { $0.append(url) } }
        )
        await controller.remoteSetupDidOpen()

        for action in row.actions {
            await controller.performRemoteSetupAction(action)
        }
        if row.reachesRunning {
            try controller.applyTailnetNodeState(.running(makeTailnetSelf()))
        }
        controller.applyTailnetNodeState(.awaitingLogin(expiredKeyURL, reason: .keyExpired))

        #expect(opened.withLock { $0 }.isEmpty)
        await controller.remoteSetupDidClose()
        await controller.stopHosting()
    }

    @Test("Sign Out first names the paired Clients on the tailnet, then keeps each Pairing with no node ID")
    func signOutNamesTailnetClientsFirstAndKeepsEachPairing() async throws {
        let tailnetPeers = try ["CLIENTA1", "CLIENTB2", "CLIENTC3"].map { nodeID in
            try makePairedPeer(name: "iPhone", tailnetNodeID: TailnetStableNodeID(validating: nodeID))
        }
        let pairings = tailnetPeers + [makePairedPeer(name: "LAN iPad", tailnetNodeID: nil)]
        let peerStore = InMemoryPeerStore(initialPeers: pairings)
        let settings = try makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        let driver = try HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())))
        let stateDirectory = try makeHostTailnetStateDirectory()
        let controller = makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver, stateDirectory: stateDirectory),
            tailnetSettings: settings,
            peerStore: peerStore
        )
        try controller.applyTailnetNodeState(.running(makeTailnetSelf()))

        await controller.performRemoteSetupAction(controller.remoteSetupStep.action ?? .retry)
        let confirmation = controller.remoteSetup.signOutConfirmation
        let logoutsBeforeConfirm = await driver.calls.filter { $0 == .logout }.count
        await controller.confirmTailnetSignOut()
        let kept = try await peerStore.loadPeers()

        #expect(confirmation?.message == "3 paired devices will lose remote access to this Mac. "
            + "They stay paired and still connect on the same Wi-Fi.")
        #expect(logoutsBeforeConfirm == 0)
        #expect(await driver.calls.filter { $0 == .logout }.count == 1)
        #expect(Set(kept.map(\.publicKeyHex)) == Set(pairings.map(\.publicKeyHex)))
        #expect(kept.compactMap(\.tailnetNodeID).isEmpty)
        #expect(settings.hasStoredSignIn == false)
        #expect(controller.remoteSetupStep == RemoteSetupStep(
            line: "Not signed in",
            action: .signIn,
            showsProgress: false
        ))
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("An expired Host offers Sign Out, and Sign Out stays offered after a Sign Out whose state files stay")
    func signOutStaysOfferedWhileSavedStateRemains() async throws {
        let stateFile = FileManager.default.temporaryDirectory
            .appending(path: "vetro-host-sign-out-\(UUID().uuidString)")
        try Data("not a directory".utf8).write(to: stateFile)
        let driver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
        let controller = try makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver, stateDirectory: stateFile),
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        )
        controller.applyTailnetNodeState(.signedOut(.notSignedIn))
        let whileExpired = controller.remoteSetupActions

        await controller.performRemoteSetupAction(.signOut)
        await controller.confirmTailnetSignOut()

        #expect(whileExpired == [.renew, .signOut])
        #expect(controller.remoteSetup.signOutFailure == .stateFilesRemain(.stateUnreadable))
        #expect(controller.remoteSetupActions.last == .signOut)
        try FileManager.default.removeItem(at: stateFile)
    }

    @Test("After a Sign Out whose logout fails, a retried sign-in that waits for approval still offers Sign Out")
    func retriedSignInThatWaitsForApprovalOffersSignOut() async throws {
        let offlineLogout = TailnetDriverError.library(code: 7, message: "control is unreachable")
        let driver = HostFakeTailnetDriver(status: .success(TailnetNodeStatus(
            backendState: .needsMachineAuth,
            signInURL: nil,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        )))
        await driver.failLogouts(with: offlineLogout)
        let stateDirectory = try makeHostTailnetStateDirectory()
        let controller = try makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver, stateDirectory: stateDirectory),
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        )
        await controller.performRemoteSetupAction(.signOut)
        await controller.confirmTailnetSignOut()
        let failure = controller.remoteSetup.signOutFailure
        let retry = controller.remoteSetupStep.action

        await controller.performRemoteSetupAction(retry ?? .retry)
        controller.applyTailnetNodeState(.awaitingApproval)

        #expect(failure == .logoutFailed(offlineLogout))
        #expect(retry == .signIn)
        #expect(controller.remoteSetupActions == [.openAdminConsole, .signOut])
        await controller.stopHosting()
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A Rename that reaches Running while Sign Out waits for it leaves no stored sign-in after the Sign Out")
    func renameThatRunsWhileSignOutWaitsLeavesNoStoredSignIn() async throws {
        let settings = try makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        let driver = try HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())))
        let tailnet = HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "Studio Mac"),
                stateDirectory: FileManager.default.temporaryDirectory
                    .appending(path: "vetro-host-rename-sign-out-\(UUID().uuidString)"),
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .seconds(3600), maxBackoff: .seconds(3600))
        )
        let controller = makeRemoteSetupHost(hostTailnet: tailnet, tailnetSettings: settings)
        let newName = try TailnetNodeName(validating: "office-vetro")
        try await controller.startHosting(port: 0)
        let restart = HostTestPauseGate()
        await driver.pauseNextStart(on: restart)

        let rename = Task { await controller.renameTailnetNode(to: newName) }
        await restart.waitUntilPaused()
        let signOut = Task { await controller.confirmTailnetSignOut() }
        await restart.release()
        await rename.value
        await signOut.value

        #expect(settings.hasStoredSignIn == false)
        #expect(controller.remoteSetup.nodeState == .signedOut(.notSignedIn))
        await controller.stopHosting()
    }

    @Test("A queued Running state that lands at the last step of Sign Out leaves no stored sign-in")
    func queuedRunningStateAtTheLastSignOutStepLeavesNoStoredSignIn() async throws {
        let settings = try makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        let peerStore = HostLoadGatedPeerStore()
        let driver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
        let stateDirectory = try makeHostTailnetStateDirectory()
        let controller = makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver, stateDirectory: stateDirectory),
            tailnetSettings: settings,
            peerStore: peerStore
        )
        let queuedRunning = try TailnetNodeState.running(makeTailnetSelf())
        let lastStep = HostTestPauseGate()
        await peerStore.pauseNextLoad(on: lastStep)

        let signOut = Task { await controller.confirmTailnetSignOut() }
        await lastStep.waitUntilPaused()
        controller.applyTailnetNodeState(queuedRunning)
        await lastStep.release()
        await signOut.value

        #expect(settings.hasStoredSignIn == false)
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A node name draft passes only as a new lowercase label of 63 bytes or fewer that ends in -vetro")
    func nodeNameDraftFollowsTheNodeNameRules() throws {
        let current = try TailnetNodeName(validating: "studio-vetro")
        let longest = String(repeating: "a", count: 57) + "-vetro"
        let rows: [(String, TailnetNodeNameDraft)] = try [
            ("office-vetro", .valid(TailnetNodeName(validating: "office-vetro"))),
            (" \(longest) ", .valid(TailnetNodeName(validating: longest))),
            ("a" + longest, .invalid),
            ("Office-vetro", .invalid),
            ("office", .invalid),
            ("studio-vetro", .unchanged)
        ]

        for (draft, expected) in rows {
            #expect(parseTailnetNodeNameDraft(draft, current: current) == expected, "draft \(draft)")
        }
    }

    @Test(
        "While Remote Setup shows, each paired Client gets 1 ping in 30 s. A closed window makes 0 pings and 0 reads",
        .timeLimit(.minutes(1))
    )
    func openWindowPingsEachPairedClientEveryThirtySeconds() async throws {
        let clientIDs = try ["CLIENTA1", "CLIENTB2", "CLIENTC3"].map(TailnetStableNodeID.init(validating:))
        let peerStore = InMemoryPeerStore(
            initialPeers: clientIDs.map { makePairedPeer(name: "iPhone", tailnetNodeID: $0) }
                + [makePairedPeer(name: "LAN iPad", tailnetNodeID: nil)]
        )
        let driver = try HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())))
        let clock = HostManualClock()
        let controller = try makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: driver),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            peerStore: peerStore,
            remoteSetupClock: clock
        )
        let interval = Duration.seconds(30)

        await controller.remoteSetupDidOpen()
        await clock.waitForSleeps(1)
        let atOpen = await driver.pingCounts(of: clientIDs)
        let firstWake = clock.pendingDeadlines
        clock.advance(by: interval)
        await clock.waitForSleeps(2)
        let afterInterval = await driver.pingCounts(of: clientIDs)
        await controller.remoteSetupDidClose()
        let sleepsAfterClose = clock.pendingDeadlines
        clock.advance(by: interval * 2)

        #expect(atOpen == [1, 1, 1])
        #expect(firstWake == [interval])
        #expect(afterInterval == [2, 2, 2])
        #expect(sleepsAfterClose.isEmpty)
        #expect(await driver.pingCounts(of: clientIDs) == [2, 2, 2])
        #expect(await driver.calls.contains(.status) == false)
    }

    @Test("While Remote Setup shows, a paired Client row follows the node status read from Idle to Direct")
    func pairedClientRowFollowsTheNodeStatusRead() async throws {
        let clientID = try TailnetStableNodeID(validating: "CLIENTA1")
        let peerStore = InMemoryPeerStore(initialPeers: [makePairedPeer(
            name: "iPhone 17 Pro",
            tailnetNodeID: clientID
        )])
        let driver = try HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(
            selfNode: makeTailnetSelf(),
            peers: [makePeerStatus(clientID, currentAddress: nil)]
        )))
        let tailnet = HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "Studio Mac"),
                stateDirectory: FileManager.default.temporaryDirectory
                    .appending(path: "vetro-host-rows-\(UUID().uuidString)"),
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .milliseconds(10), maxBackoff: .milliseconds(80))
        )
        let controller = try makeRemoteSetupHost(
            hostTailnet: tailnet,
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true),
            peerStore: peerStore,
            remoteSetupClock: HostManualClock()
        )
        try await controller.startHosting(port: 0)
        await controller.remoteSetupDidOpen()

        try await waitUntilMain { controller.remoteSetupPairedClients.first?.pathWord == "Idle" }
        try await driver.setStatus(.success(makeRunningTailnetStatus(
            selfNode: makeTailnetSelf(),
            peers: [makePeerStatus(clientID, currentAddress: "203.0.113.5:41641")]
        )))
        try await waitUntilMain { controller.remoteSetupPairedClients.first?.pathWord == "Direct" }

        #expect(controller.remoteSetupPairedClients.map(\.pathWord) == ["Direct"])
        await controller.remoteSetupDidClose()
        await controller.stopHosting()
    }

    @Test("A paired Client row drops its path word and node name when the node stops")
    func pairedClientRowDropsItsPathWhenTheNodeStops() async throws {
        let clientID = try TailnetStableNodeID(validating: "CLIENTA1")
        let pairing = makePairedPeer(name: "iPhone 17 Pro", tailnetNodeID: clientID)
        let controller = try makeRemoteSetupHost(
            hostTailnet: nil,
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true),
            peerStore: InMemoryPeerStore(initialPeers: [pairing])
        )
        await controller.remoteSetupDidOpen()
        try controller.applyTailnetNodeState(.running(makeTailnetSelf()))
        controller.remoteSetup.status = try makeRunningTailnetStatus(
            selfNode: makeTailnetSelf(),
            peers: [makePeerStatus(clientID, currentAddress: "203.0.113.5:41641")]
        )
        let whileRunning = controller.remoteSetupPairedClients.map(\.pathWord)

        controller.applyTailnetNodeState(.failed(.library(code: 1)))

        #expect(whileRunning == ["Direct"])
        #expect(controller.remoteSetupPairedClients == [RemoteSetupPairedClientRow(
            id: pairing.publicKeyHex,
            deviceName: "iPhone 17 Pro",
            nodeName: nil,
            path: nil,
            pairedAt: Date(timeIntervalSince1970: 1)
        )])
        let lines = controller.remoteSetupPairedClients.map {
            $0.line(isConnected: false, dateFormat: Self.pairingDay)
        }
        #expect(lines == ["Paired 1 January 1970"])
    }

    @Test("Waiting for approval opens the Machines page of the admin console filtered to the node name")
    func approvalOpensTheMachinesPageFilteredToTheNodeName() async throws {
        let opened = Mutex<[URL]>([])
        let controller = try makeRemoteSetupHost(
            hostTailnet: nil,
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            openURL: { url in opened.withLock { $0.append(url) } }
        )
        controller.applyTailnetNodeState(.awaitingApproval)

        await controller.performRemoteSetupAction(controller.remoteSetupStep.action ?? .retry)

        #expect(opened.withLock { $0 }.map(\.absoluteString) == [
            "https://login.tailscale.com/admin/machines?q=studio-mac-vetro"
        ])
    }
}

struct EndedSignInAskRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let backendState: TailnetBackendState
    let actions: [RemoteSetupAction]
    let reachesRunning: Bool
}

func makePeerStatus(_ nodeID: TailnetStableNodeID, currentAddress: String?) -> TailnetPeerStatus {
    TailnetPeerStatus(
        stableNodeID: nodeID,
        hostName: "iPhone",
        dnsName: "iphone-17-pro-vetro.tail1a2b3.ts.net.",
        pathInput: TailnetPeerPathInput(
            isOnline: true,
            currentAddress: currentAddress,
            peerRelayAddress: nil,
            isActive: false
        ),
        lastPing: nil
    )
}
