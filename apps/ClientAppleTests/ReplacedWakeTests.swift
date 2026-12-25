import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@Suite("Two wake requests at the same time", .serialized)
@MainActor
struct ReplacedWakeTests {
    @Test("A second wake of the same Mac stops the first one, and both read the same answer [control:wake-replaced]")
    func secondWakeReplacesTheFirst() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        let effects = harness.effects
        let probes = WakeCounterBox()
        let entered = WakeAsyncGate()
        let stopped = WakeAsyncGate()
        store.wakeOnLANClientOverride = makeClient(effects: effects) {
            probes.increment()
            guard probes.value == 1 else {
                return
            }
            await entered.signal()
            await withTaskCancellationHandler {
                await stopped.wait()
            } onCancel: {
                effects.append("stopped")
                Task { await stopped.signal() }
            }
        }
        let bookID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: harness.book.publicKeyHex)

        let first = Task { await store.handleOSSurfaceWakeRequest(hostID: bookID) }
        await entered.wait()
        let second = await store.handleOSSurfaceWakeRequest(hostID: bookID)
        await stopped.signal()

        let awake = OSSurfaceWakeExecutionResult.ready(
            HostPowerUpdate(hostID: bookID, hostName: "MacBook Pro", powerState: .awake),
            route: .localNetwork(host: "192.168.1.21", port: 54321)
        )
        #expect(second == awake)
        #expect(await first.value == awake)
        #expect(effects.entries == ["wake", "stopped", "wake"])
        #expect(store.activeWakeIntentTasks.isEmpty)
    }

    @Test("A wake of another Mac runs next to the first one [control:wake-other-mac]")
    func wakeOfAnotherMacKeepsTheFirst() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        let bothRun = WakeCounterBox()
        let gate = WakeAsyncGate()
        store.wakeOnLANClientOverride = makeClient(effects: harness.effects) {
            bothRun.increment()
            if bothRun.value == 2 {
                await gate.signal()
            }
            await gate.wait()
        }
        let ids = [harness.book, harness.studio].map {
            WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex)
        }

        let wakes = ids.map { id in Task { await store.handleOSSurfaceWakeRequest(hostID: id) } }
        for wake in wakes {
            guard case .ready = await wake.value else {
                Issue.record("Each Mac must wake")
                return
            }
        }
        #expect(bothRun.value == 2)
    }

    private func makeClient(
        effects: WakeEffectLog,
        probe: @escaping @Sendable () async -> Void
    ) -> WakeOnLANClient {
        let target = WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])
        return WakeOnLANClient(
            broadcastTargets: { [target] },
            sendBroadcast: { _, _, _ in effects.append("wake") },
            hostAddressResolver: { [$0] },
            probeHost: { _, _, _, _ in await probe() },
            sleep: { _ in }
        )
    }
}
