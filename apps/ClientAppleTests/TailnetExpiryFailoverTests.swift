import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Failover at Once When the Tailnet Node Is Lost", .serialized, .timeLimit(.minutes(1)))
struct TailnetExpiryFailoverTests {
    enum Outcome: Equatable {
        case lanSession
        case exhausted(String)
        case keptTailnetSession
        case keptLANSession
    }

    struct NodeLossRow: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let state: TailnetNodeState
        let hasLANRoute: Bool
        var startsOnLAN = false
        let outcome: Outcome
    }

    @Test(
        "A lost node ends the Session, fails over at once and keeps each Host [control:nodeloss-client-failover]",
        arguments: try [
            NodeLossRow(
                testDescription: "expired key with a LAN route",
                state: .signedOut(.keyExpired),
                hasLANRoute: true,
                outcome: .lanSession
            ),
            NodeLossRow(
                testDescription: "awaiting a sign-in",
                state: .awaitingLogin(signInURL(), reason: .notSignedIn),
                hasLANRoute: true,
                outcome: .lanSession
            ),
            NodeLossRow(
                testDescription: "waiting for device approval",
                state: .awaitingApproval,
                hasLANRoute: true,
                outcome: .lanSession
            ),
            NodeLossRow(testDescription: "stopped", state: .stopped, hasLANRoute: true, outcome: .lanSession),
            NodeLossRow(
                testDescription: "two failed status reads",
                state: .failed(.library(code: 7)),
                hasLANRoute: true,
                outcome: .lanSession
            ),
            NodeLossRow(
                testDescription: "expired key with no LAN route",
                state: .signedOut(.keyExpired),
                hasLANRoute: false,
                outcome: .exhausted("Tailscale does not reach this Mac now. Open Settings, then Tailscale.")
            ),
            NodeLossRow(
                testDescription: "a node that starts again",
                state: .starting,
                hasLANRoute: true,
                outcome: .keptTailnetSession
            ),
            NodeLossRow(
                testDescription: "expired key during a LAN Session",
                state: .signedOut(.keyExpired),
                hasLANRoute: true,
                startsOnLAN: true,
                outcome: .keptLANSession
            )
        ]
    )
    func lostNodeStartsFailoverAtOnce(row: NodeLossRow) async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let pairedHosts = try await savePairedHosts(studioHasLANRoute: row.hasLANRoute, in: hostStore)
        let nodeRuns = AtomicBox(true)
        let lanInReach = AtomicBox(row.startsOnLAN)
        let store = makeStore(hostStore: hostStore, keychain: keychain, nodeRuns: nodeRuns, lanInReach: lanInReach)
        await store.startDiscoveryAndLoad()
        store.beginAutomaticFailover(for: pairedHosts[0], reason: "open the first Session")
        await store.failoverTask?.value
        let tailnetRoute = try studioTailnetRoute()
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.30", port: 54321)
        #expect(store.activeTransportRoute == (row.startsOnLAN ? lanRoute : tailnetRoute))

        nodeRuns.set(false)
        lanInReach.set(true)
        await store.receiveTailnetState(row.state)
        let failoverStartedInThatUpdate = store.failoverStatus.isReconnecting
        await store.failoverTask?.value

        switch row.outcome {
        case .lanSession:
            #expect(failoverStartedInThatUpdate)
            #expect(store.connectionState.isConnected)
            #expect(store.activeTransportRoute == lanRoute)
        case let .exhausted(detail):
            #expect(failoverStartedInThatUpdate)
            if case let .exhausted(hostName, actualDetail) = store.failoverStatus {
                #expect(hostName == "Studio Mac")
                #expect(String(localized: actualDetail) == detail)
            } else {
                Issue.record("Expected exhausted failover status, got \(String(describing: store.failoverStatus))")
            }
        case .keptTailnetSession, .keptLANSession:
            #expect(!failoverStartedInThatUpdate)
            #expect(store.connectionState.isConnected)
            #expect(store.activeTransportRoute == (row.outcome == .keptLANSession ? lanRoute : tailnetRoute))
        }
        #expect(Set(store.pairedHosts.map(\.publicKeyHex)) == Set(pairedHosts.map(\.publicKeyHex)))

        await store.disconnect(reason: "test finished")
    }

    private func savePairedHosts(
        studioHasLANRoute: Bool,
        in hostStore: PairedHostStore
    ) async throws -> [PairedHostRecord] {
        let studio = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: (studioHasLANRoute ? ["lan://\(lanTarget)"] : []) + [studioTailnetEndpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let otherHosts = ["Office Mac", "Home Mac"].enumerated().map { index, name in
            PairedHostRecord(
                hostName: name,
                publicKeyHex: NoisePrivateKey().publicKey.hexString,
                endpoints: ["lan://192.168.1.\(41 + index):54321"],
                pairedAtUnixSeconds: 1001 + Int64(index),
                lastConnectedAtUnixSeconds: nil
            )
        }
        for record in [studio] + otherHosts {
            try await hostStore.saveHost(record)
        }
        return [studio] + otherHosts
    }

    private func makeStore(
        hostStore: PairedHostStore,
        keychain: InMemoryClientKeychainBackend,
        nodeRuns: AtomicBox<Bool>,
        lanInReach: AtomicBox<Bool>
    ) -> WorkspaceStore {
        WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                ScriptedFailoverTransport(behaviorByTarget: [
                    tailnetTarget: .succeed(welcomeHost: "Studio Mac"),
                    lanTarget: .succeed(welcomeHost: "Studio Mac")
                ])
            },
            connectionCheckProber: { host, port, _, _ throws(NetworkAdapterError) in
                guard tailnetTarget == "\(host):\(port)" || lanInReach.get() else {
                    throw .connectionFailed("the LAN of the Host is out of reach")
                }
                return 3
            },
            tailnetDialEndpoint: { _ in nodeRuns.get() ? QuicDialEndpoint(host: "100.80.12.9", port: 54321) : nil },
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 2, staggerDelay: .zero, sleeper: { _ in })
        )
    }
}

private let lanTarget = "192.168.1.30:54321"
private let tailnetTarget = "100.80.12.9:54321"

private func signInURL() throws -> URL {
    try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
}
