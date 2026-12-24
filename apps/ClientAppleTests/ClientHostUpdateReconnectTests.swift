import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Remote Mac Update Reconnect Verification and Cancellation", .serialized)
struct ClientHostUpdateReconnectTests {
    @Test("Reconnect to unchanged Host version does not claim target version was installed")
    func reconnectToUnchangedHostVersionReportsHonestNotice() async throws {
        let initialTransport = ScriptedHostUpdateTransport(connectMode: .welcome(
            features: .v1Baseline,
            inputEnabled: true
        ))
        let unchangedTransport = ScriptedHostUpdateTransport(connectMode: .welcome(
            features: .v1Baseline,
            inputEnabled: true
        ))
        let transports = Mutex<[ScriptedHostUpdateTransport]>([initialTransport, unchangedTransport])
        let store = try await makeHostUpdateReconnectStore(
            transportFactory: { _ in
                transports.withLock { queue in
                    queue.isEmpty
                        ? ScriptedHostUpdateTransport(connectMode: .fail(.connectionFailed("offline")))
                        : queue.removeFirst()
                }
            },
            probe: { _, _, _, _ throws(NetworkAdapterError) in 2 },
            failoverConfig: FailoverConfiguration(
                maxCycles: 3,
                baseBackoffSeconds: 0.01,
                maxBackoffSeconds: 0.02,
                staggerDelay: .milliseconds(5),
                probeTimeoutSeconds: 0.5,
                connectTimeoutSeconds: 1.0,
                welcomeTimeoutSeconds: 1.0
            )
        )

        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try await initialTransport.enqueueControl(
            .hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .relaunching(target)))
        )
        try await initialTransport.enqueueControl(.revokeSession(reason: .hostUpdating))

        try await ClientCareTestSupport.waitUntilCareCondition {
            store.connectionState.isConnected
                && store.failoverStatus == .idle
                && store.hostUpdateState.pendingPostUpdateVerification != nil
        }
        try await ClientCareTestSupport.waitUntilCareCondition {
            await unchangedTransport.sentControlMessages.contains(.checkHostUpdate)
        }
        #expect(store.hostUpdateState.completionNotice == nil)

        try await unchangedTransport.enqueueControl(
            .hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .upToDate))
        )
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.hostUpdateState.completionNotice != nil
        }
        #expect(store.hostUpdateState.currentVersion == current)
        #expect(
            store.hostUpdateState.completionNotice.map { String(localized: $0) }
                == String(localized: ClientHostUpdateCopy.versionUnchangedMessage(
                    hostName: "Studio Mac",
                    currentVersion: "1.0.0"
                ))
        )

        await store.disconnect(reason: "test complete")
    }

    @Test("Backgrounding or Privacy Lock cancels post-update auto-reconnect cleanly")
    func backgroundingCancelsPostUpdateReconnectCleanly() async throws {
        let initialTransport = ScriptedHostUpdateTransport(connectMode: .welcome(
            features: .v1Baseline,
            inputEnabled: true
        ))
        let deliveredInitial = Mutex(false)
        let store = try await makeHostUpdateReconnectStore(
            transportFactory: { _ in
                let isFirst = deliveredInitial.withLock { delivered -> Bool in
                    guard !delivered else { return false }
                    delivered = true
                    return true
                }
                return isFirst
                    ? initialTransport
                    : ScriptedHostUpdateTransport(connectMode: .fail(.connectionFailed("restarting")))
            },
            probe: { _, _, _, _ throws(NetworkAdapterError) in
                throw .connectionFailed("restarting")
            },
            failoverConfig: FailoverConfiguration(
                maxCycles: 6,
                baseBackoffSeconds: 5.0,
                maxBackoffSeconds: 5.0,
                staggerDelay: .milliseconds(5),
                probeTimeoutSeconds: 0.2,
                connectTimeoutSeconds: 0.2,
                welcomeTimeoutSeconds: 0.2
            )
        )

        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try await initialTransport.enqueueControl(
            .hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .relaunching(target)))
        )
        try await initialTransport.enqueueControl(.revokeSession(reason: .hostUpdating))

        try await ClientCareTestSupport.waitUntilCareCondition {
            if case .reconnectingAfterHostUpdate = store.failoverStatus {
                return true
            }
            return false
        }

        _ = store.applyScenePhaseChangeSynchronously(.background)
        #expect(store.failoverStatus == .idle)
        #expect(store.connectionState == .disconnected)
    }

    @Test("Backgrounding during transport teardown cancels post-update reconnect before it starts")
    func backgroundingDuringTeardownCancelsPostUpdateReconnect() async throws {
        let initialTransport = ScriptedHostUpdateTransport(
            connectMode: .welcome(features: .v1Baseline, inputEnabled: true),
            holdClose: true
        )
        let dialAttempts = Mutex(0)
        let deliveredInitial = Mutex(false)
        let store = try await makeHostUpdateReconnectStore(
            transportFactory: { _ in
                let isFirst = deliveredInitial.withLock { delivered -> Bool in
                    guard !delivered else { return false }
                    delivered = true
                    return true
                }
                if isFirst {
                    return initialTransport
                }
                dialAttempts.withLock { $0 += 1 }
                return ScriptedHostUpdateTransport(connectMode: .fail(.connectionFailed("restarting")))
            },
            probe: { _, _, _, _ throws(NetworkAdapterError) in 2 },
            failoverConfig: FailoverConfiguration(
                maxCycles: 4,
                baseBackoffSeconds: 0.01,
                maxBackoffSeconds: 0.02,
                staggerDelay: .milliseconds(5),
                probeTimeoutSeconds: 0.2,
                connectTimeoutSeconds: 0.2,
                welcomeTimeoutSeconds: 0.2
            )
        )

        let receiveLoop = try #require(store.receiveLoopTask)
        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try await initialTransport.enqueueControl(
            .hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .relaunching(target)))
        )
        try await initialTransport.enqueueControl(.revokeSession(reason: .hostUpdating))

        try await ClientCareTestSupport.waitUntilCareCondition {
            await initialTransport.isWaitingInClose
        }
        _ = store.applyScenePhaseChangeSynchronously(.background)
        await initialTransport.releaseClose()
        await receiveLoop.value

        #expect(store.failoverStatus == .idle)
        #expect(store.pendingHostUpdateReconnect == nil)
        #expect(dialAttempts.withLock { $0 } == 0)
    }
}
