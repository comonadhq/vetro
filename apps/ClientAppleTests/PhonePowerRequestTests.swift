import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@Suite("Power requests of the phone end at the right time", .serialized)
@MainActor
struct PhonePowerRequestTests {
    @Test("A phone that locks ends a quick action and a wake with no app process [control:fallback-ends-at-lock]")
    func lockEndsTheFallbackActions() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let center = NotificationCenter()
        let powerGate = LifecycleGate()
        let wakeGate = LifecycleGate()
        let effects = harness.effects
        let power = makeFallbackPower(harness, center: center, gate: powerGate)
        let wake = makeFallbackWake(harness, center: center, gate: wakeGate)
        let sleeping = Task { await power.runPowerIntent(hostID: harness.bookID, action: .sleep) }
        let waking = Task { await wake.runWakeIntent(hostID: harness.bookID) }
        await powerGate.waitUntilEntered()
        await wakeGate.waitUntilEntered()

        center.post(name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
        await powerGate.release()
        await wakeGate.release()

        #expect(await sleeping.value == .failed(.keychainLocked))
        #expect(await waking.value == .failed(.keychainLocked))
        #expect(effects.entries == ["wake"])
    }

    @Test("A quick action keeps the answer of the Mac when the phone locks right after it")
    func lockAfterTheAnswerChangesNothing() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let center = NotificationCenter()
        let gate = LifecycleGate()
        await gate.release()
        let power = makeFallbackPower(harness, center: center, gate: gate, afterAnswer: {
            center.post(name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
        })

        let result = await power.runPowerIntent(hostID: harness.bookID, action: .lock)

        #expect(result == .succeeded(
            HostPowerUpdate(hostID: harness.bookID, hostName: "MacBook Pro", powerState: .locked)
        ))
        #expect(harness.effects.entries == ["lock"])
    }

    @Test("A quick Sleep with no app process forgets the Mac that was left open [control:fallback-sleep-forgets]")
    func fallbackSleepForgetsTheMac() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let gate = LifecycleGate()
        await gate.release()
        let power = makeFallbackPower(harness, center: NotificationCenter(), gate: gate)

        _ = await power.runPowerIntent(hostID: harness.bookID, action: .sleep)

        #expect(harness.effects.entries == ["sleep", "forget"])
    }

    @Test("Removing a Mac ends its quick action, and the other Mac keeps its own [control:removed-mac-no-action]")
    func removedMacGetsNoAction() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        let effects = harness.effects
        let gate = LifecycleGate()
        let started = AsyncStream<Void>.makeStream()
        store.shortPowerQUICSenderOverride = { request, host, _ throws(NetworkAdapterError) in
            started.continuation.yield()
            await gate.enterAndWait()
            guard !Task.isCancelled, await request.canSendPowerFrame() else {
                throw .powerActionCancelledByCaller
            }
            effects.append("\(request.action) \(host)")
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let removed = Task { await harness.lock(harness.bookID) }
        let kept = Task { await harness.lock(harness.studioID) }
        for await _ in started.stream.prefix(2) {}

        await store.removeHost(harness.book)
        await gate.release()

        #expect(await removed.value == .failed(.hostNotFound))
        #expect(await kept.value == .succeeded(
            HostPowerUpdate(hostID: harness.studioID, hostName: "Studio Mac", powerState: .locked)
        ))
        #expect(effects.entries == ["probe 192.168.1.20", "lock 192.168.1.20"])
        #expect(store.lastErrorMessage == nil)
        #expect(store.activePowerActionTasks.isEmpty)
    }

    @Test(
        "Removing a Mac clears only its own waiting Control Center request [control:removed-mac-no-request]",
        arguments: [true, false]
    )
    func removedMacClearsItsWaitingRequest(removesTheTarget: Bool) async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        store.pendingControlCenterPowerRequest = PendingControlCenterPowerRequest(
            request: OSSurfacePowerRequest(hostID: harness.bookID, action: .sleep, source: .controlCenter),
            lockGeneration: 0
        )

        await store.removeHost(removesTheTarget ? harness.book : harness.studio)

        #expect((store.pendingControlCenterPowerRequest == nil) == removesTheTarget)
    }

    private func makeFallbackPower(
        _ harness: PlanHarness,
        center: NotificationCenter,
        gate: LifecycleGate,
        afterAnswer: @escaping @Sendable () -> Void = {}
    ) -> OSSurfacePowerCoordinator {
        let store = harness.store
        let effects = harness.effects
        return .makeLiveFallback(dependencies: FallbackPowerDependencies(
            authorizationState: { Self.unlocked },
            hostStore: store.hostStore,
            identityStore: store.identityStore,
            authStore: store.cloudflareAuthStore,
            entitlementAdapter: store.entitlementAdapter,
            snapshotStore: store.widgetSnapshotStore,
            reloadTimelines: {},
            shortPowerSender: { action, record, hostPublicKey, _, canSendPowerFrame in
                await ShortPowerActionClient(
                    hostAddressResolver: { [$0] },
                    sendQUIC: { request, _, _ throws(NetworkAdapterError) in
                        await gate.enterAndWait()
                        guard !Task.isCancelled, await request.canSendPowerFrame() else {
                            throw .powerActionCancelledByCaller
                        }
                        effects.append("\(request.action)")
                        afterAnswer()
                        return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
                    },
                    sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
                ).sendPowerAction(
                    action,
                    routes: record.parsedRoutes,
                    hostPublicKey: hostPublicKey,
                    canSendPowerFrame: canSendPowerFrame
                )
            },
            deviceLock: DeviceLockWatch(center: center),
            forgetLeftOpenMac: { effects.append($0 == harness.book.publicKeyHex ? "forget" : $0) }
        ))
    }

    private func makeFallbackWake(
        _ harness: PlanHarness,
        center: NotificationCenter,
        gate: LifecycleGate
    ) -> OSSurfaceWakeCoordinator {
        let store = harness.store
        let effects = harness.effects
        let target = WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])
        return .makeLiveFallback(dependencies: FallbackWakeDependencies(
            authorizationState: { Self.unlocked },
            hostStore: store.hostStore,
            identityStore: store.identityStore,
            entitlementAdapter: store.entitlementAdapter,
            snapshotStore: store.widgetSnapshotStore,
            reloadTimelines: {},
            entitlementStatus: { .granted },
            hasLocalNetwork: { true },
            wakeExecutor: { request, _ in
                await WakeOnLANClient(
                    broadcastTargets: { [target] },
                    sendBroadcast: { _, _, _ in effects.append("wake") },
                    hostAddressResolver: { _ in ["192.168.1.21"] },
                    probeHost: { _, _, _, _ throws(NetworkAdapterError) in
                        await gate.enterAndWait()
                        throw .requestTimedOut
                    },
                    sleep: { _ in }
                ).wakeHost(request)
            },
            timeoutSeconds: 5,
            deviceLock: DeviceLockWatch(center: center)
        ))
    }

    nonisolated static let unlocked = PowerAuthorizationState(
        isAppLocked: false,
        lockGeneration: 0,
        isProtectedDataAvailable: true
    )
}

extension PlanHarness {
    var bookID: UUID {
        WidgetHostSnapshot.stableHostID(forPublicKeyHex: book.publicKeyHex)
    }

    var studioID: UUID {
        WidgetHostSnapshot.stableHostID(forPublicKeyHex: studio.publicKeyHex)
    }

    func sleepBook() async -> OSSurfacePowerExecutionResult {
        await store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: bookID, action: .sleep, source: .appIntent)
        )
    }

    func lock(_ hostID: UUID) async -> OSSurfacePowerExecutionResult {
        await store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: hostID, action: .lock, source: .appIntent)
        )
    }
}
