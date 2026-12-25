import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore

@Suite("Wake-on-LAN Broadcast and Readiness Client")
struct WakeOnLANClientTests {
    private static let sampleTarget = WakeOnLANInterfaceTarget(
        interfaceIndex: 4,
        broadcastAddresses: ["192.168.1.255", "255.255.255.255"]
    )

    @Test(
        "WakeOnLANBroadcastTargets selects LAN subnets and excludes virtual adapters [control:wake-on-lan-client]"
    )
    func broadcastTargetComputation() {
        let targets = WakeOnLANBroadcastTargets.computeBoundTargets(from: [
            makeInterface("lo0", index: 1, ip: "127.0.0.1", mask: "255.0.0.0", loopback: true),
            makeInterface("utun4", index: 2, ip: "100.88.1.4", mask: "255.192.0.0"),
            makeInterface("en0", index: 4, ip: "192.168.1.42", mask: "255.255.255.0"),
            makeInterface("en5", index: 9, ip: "10.20.30.40", mask: "255.255.0.0"),
            makeInterface("en6", index: 10, ip: "169.254.1.2", mask: "255.255.0.0"),
            makeInterface("pdp_ip0", index: 11, ip: "10.99.0.5", mask: "255.255.255.0", broadcast: false, ptp: true),
            makeInterface("en7", index: 12, ip: "192.168.50.10", mask: "255.255.255.0", broadcast: false),
            makeInterface("en8", index: 13, ip: "192.168.60.10", mask: "255.255.255.0", ptp: true)
        ])
        #expect(targets == [
            WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255", "255.255.255.255"]),
            WakeOnLANInterfaceTarget(interfaceIndex: 9, broadcastAddresses: ["10.20.255.255", "255.255.255.255"])
        ])

        let emptyTargets = WakeOnLANBroadcastTargets.computeBoundTargets(from: [
            makeInterface("utun4", index: 2, ip: "100.88.1.4", mask: "255.192.0.0"),
            makeInterface("pdp_ip0", index: 11, ip: "10.99.0.5", mask: "255.255.255.0")
        ])
        #expect(emptyTargets.isEmpty)
    }

    @Test("A wake sends to the first 4 different addresses in their order [control:wake-address-limit]")
    func wakeSendsToFourAddresses() async throws {
        let addresses = try (1 ... 5).map { try MACAddress(parsing: "02:11:22:33:44:0\($0)") }
        let sentTo = LockedBox<[MACAddress?]>([])
        let client = WakeOnLANClient(
            broadcastTargets: { [Self.sampleTarget] },
            sendBroadcast: { packet, _, _ in
                sentTo.withLock { $0.append(WakeOnLANPacket.parseMagicPacket(packet)) }
            },
            hostAddressResolver: { [$0] },
            probeHost: { _, _, _, _ in },
            sleep: { _ in }
        )

        _ = try await client.wakeHost(WakeOnLANRequest(
            macAddresses: [addresses[0]] + addresses,
            lanRoutes: [.localNetwork(host: "192.168.1.20", port: 51234)],
            hostPublicKey: NoisePrivateKey().publicKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted
        )).get()

        #expect(sentTo.withLock { $0 } == Array(addresses.prefix(4)))
    }

    @Test("Missing entitlement, missing MAC, off-LAN path, or blocked guard sends 0 broadcasts")
    func preflightRefusalsSendZeroBroadcasts() async throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let sentPackets = LockedBox<[Data]>([])
        let probeCalls = LockedBox<Int>(0)

        let client = WakeOnLANClient(
            broadcastTargets: { [Self.sampleTarget] },
            sendBroadcast: { packet, _, _ in
                sentPackets.withLock { $0.append(packet) }
            },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ in
                probeCalls.withLock { $0 += 1 }
            },
            sleep: { _ in }
        )

        let missingEnt = await client.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoutes: [lanRoute],
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .missing
        ))
        #expect(missingEnt == .failure(.missingEntitlement))

        let missingMAC = await client.wakeHost(WakeOnLANRequest(
            macAddresses: [],
            lanRoutes: [lanRoute],
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted
        ))
        #expect(missingMAC == .failure(.missingMACAddress))

        let offLAN = await client.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoutes: [lanRoute],
            hostPublicKey: hostKey,
            hasLocalNetwork: { false },
            entitlementStatus: .granted
        ))
        #expect(offLAN == .failure(.notOnLocalNetwork))

        let tailnetOnly = try await client.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoutes: [.tailnet(TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net"))],
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted
        ))
        #expect(tailnetOnly == .failure(.notOnLocalNetwork))

        let blockedGuard = await client.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoutes: [lanRoute],
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted,
            canProceed: { false }
        ))
        #expect(blockedGuard == .failure(.cancelled))

        #expect(sentPackets.value.isEmpty)
        #expect(probeCalls.value == 0)
    }

    @Test("WakeOnLANClient broadcasts valid 102-byte magic packets and succeeds when Host answers Noise probe")
    func broadcastsAndSucceedsOnProbeReadiness() async throws {
        let mac = try MACAddress(parsing: "a4:83:e7:01:02:03")
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let sentPackets = LockedBox<[RecordedBroadcast]>([])
        let probeAttempt = LockedBox<Int>(0)

        let client = WakeOnLANClient(
            broadcastTargets: { [Self.sampleTarget] },
            sendBroadcast: { packet, targets, port in
                sentPackets.withLock {
                    $0.append(RecordedBroadcast(packet: packet, targets: targets, port: port))
                }
            },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { host, port, key, _ throws(NetworkAdapterError) in
                #expect(host == "192.168.1.20")
                #expect(port == 51234)
                #expect(key == hostKey)
                let current = probeAttempt.withLock { count -> Int in
                    count += 1
                    return count
                }
                if current < 2 {
                    throw .requestTimedOut
                }
            },
            sleep: { _ in },
            maxProbeAttempts: 5
        )

        let outcome = await client.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoutes: [lanRoute],
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted,
            timeoutSeconds: 5.0,
            burstCount: 3,
            probeIntervalSeconds: 0.01
        ))

        #expect(outcome == .success(WakeOnLANReady(route: lanRoute, broadcastsSent: 2, probeAttempts: 2)))
        let broadcasts = sentPackets.value
        #expect(broadcasts.count == 2)
        for entry in broadcasts {
            #expect(entry.packet == WakeOnLANPacket.buildMagicPacket(for: mac))
            #expect(entry.targets == [Self.sampleTarget])
            #expect(entry.port == 9)
        }
    }

    @Test("A wake waits for its own Mac when another Mac answers at the address [control:wake-another-mac]")
    func wakeWaitsForItsOwnMac() async throws {
        let answers = LockedBox<[NetworkAdapterError?]>([.noise(.authenticationFailed), nil])
        let client = WakeOnLANClient(
            broadcastTargets: { [Self.sampleTarget] },
            sendBroadcast: { _, _, _ in },
            hostAddressResolver: { [$0] },
            probeHost: { _, _, _, _ throws(NetworkAdapterError) in
                if let error = answers.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) {
                    throw error
                }
            },
            sleep: { _ in }
        )

        _ = try await client.wakeHost(WakeOnLANRequest(
            macAddresses: [MACAddress(parsing: "02:11:22:33:44:55")],
            lanRoutes: [.localNetwork(host: "192.168.1.20", port: 51234)],
            hostPublicKey: NoisePrivateKey().publicKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted
        )).get()

        #expect(answers.withLock(\.isEmpty))
    }

    @Test("A wake asks each saved local address of the Mac [control:new-address-wake]")
    func wakeAsksEachLocalAddress() async throws {
        let route = { TransportRoute.localNetwork(host: $0, port: 47800) }
        let client = WakeOnLANClient(
            broadcastTargets: { [Self.sampleTarget] },
            sendBroadcast: { _, _, _ in },
            hostAddressResolver: { [$0] },
            probeHost: { host, _, _, _ throws(NetworkAdapterError) in
                guard host == "192.168.1.20" else {
                    throw .requestTimedOut
                }
            },
            sleep: { _ in }
        )

        let ready = try await client.wakeHost(WakeOnLANRequest(
            macAddresses: [MACAddress(parsing: "02:11:22:33:44:55")],
            lanRoutes: [route("10.0.0.7"), route("192.168.1.20")],
            hostPublicKey: NoisePrivateKey().publicKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted
        )).get()

        #expect(ready == WakeOnLANReady(route: route("192.168.1.20"), broadcastsSent: 1, probeAttempts: 1))
    }

    @Test("WakeOnLANClient returns timedOut when Mac stays asleep")
    func wakeTimeoutStopsAfterBurstLimit() async throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let timeoutBroadcasts = LockedBox<Int>(0)
        let timeoutClient = WakeOnLANClient(
            broadcastTargets: { [Self.sampleTarget] },
            sendBroadcast: { _, _, _ in
                timeoutBroadcasts.withLock { $0 += 1 }
            },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ throws(NetworkAdapterError) in
                throw .requestTimedOut
            },
            sleep: { _ in },
            maxProbeAttempts: 4
        )
        let timedOut = await timeoutClient.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoutes: [lanRoute],
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted,
            timeoutSeconds: 5.0,
            burstCount: 2,
            probeIntervalSeconds: 0.01
        ))
        #expect(timedOut == .failure(.timedOut))
        #expect(timeoutBroadcasts.value == 2)
    }

    @Test("WakeOnLANClient stops immediately on permissionDenied or lock cancellation")
    func permissionDeniedAndLockCancellation() async throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)

        let deniedClient = WakeOnLANClient(
            broadcastTargets: { [Self.sampleTarget] },
            sendBroadcast: { _, _, _ throws(WakeOnLANBroadcastError) in
                throw .permissionDenied
            },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ in },
            sleep: { _ in }
        )
        let denied = await deniedClient.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoutes: [lanRoute],
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted
        ))
        #expect(denied == .failure(.localNetworkPermissionDenied))

        let allowedFlag = LockedBox<Bool>(true)
        let lockCancelClient = WakeOnLANClient(
            broadcastTargets: { [Self.sampleTarget] },
            sendBroadcast: { _, _, _ in },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ in
                allowedFlag.withLock { $0 = false }
            },
            sleep: { _ in }
        )
        let cancelledOnLock = await lockCancelClient.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoutes: [lanRoute],
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted,
            canProceed: { allowedFlag.value }
        ))
        #expect(cancelledOnLock == .failure(.cancelled))
    }

    private func makeInterface(
        _ name: String,
        index: UInt32,
        ip: String,
        mask: String,
        loopback: Bool = false,
        broadcast: Bool = true,
        ptp: Bool = false
    ) -> LocalIPv4BroadcastInterface {
        LocalIPv4BroadcastInterface(
            interfaceName: name,
            interfaceIndex: index,
            ipv4Address: ip,
            netmask: mask,
            isLoopback: loopback,
            isUpAndRunning: true,
            isBroadcastCapable: broadcast,
            isPointToPoint: ptp
        )
    }
}

private struct RecordedBroadcast: Sendable {
    let packet: Data
    let targets: [WakeOnLANInterfaceTarget]
    let port: UInt16
}

private final class LockedBox<T: Sendable>: Sendable {
    private let mutex: Mutex<T>

    init(_ initial: T) {
        mutex = Mutex(initial)
    }

    var value: T {
        mutex.withLock { $0 }
    }

    @discardableResult
    func withLock<R: Sendable>(_ body: (inout T) -> R) -> R {
        mutex.withLock { state in
            body(&state)
        }
    }
}
