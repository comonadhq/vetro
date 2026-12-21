import CoreProtocol
import CryptoNoise
import Darwin
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore

@Suite("Wake-on-LAN RFC 1918 Targets, Bound Socket, and Burst Recheck")
struct WakeOnLANBoundSocketTests {
    @Test(
        "Target computation keeps only RFC 1918 LAN targets [control:wake-on-lan-private-targets]"
    )
    func targetComputationKeepsOnlyPrivateRFC1918AndContiguousMasks() {
        let targets = WakeOnLANBroadcastTargets.computeBoundTargets(from: [
            makeInterface("en0", index: 2, ip: "198.51.100.10", mask: "255.255.255.0"),
            makeInterface("en1", index: 3, ip: "8.8.8.8", mask: "255.255.255.0"),
            makeInterface("en2", index: 4, ip: "192.168.10.2", mask: "255.255.255.254"),
            makeInterface("en3", index: 5, ip: "192.168.11.2", mask: "255.255.255.255"),
            makeInterface("en4", index: 6, ip: "192.168.20.2", mask: "255.0.255.0"),
            makeInterface("en5", index: 7, ip: "192.168.21.2", mask: "255.255.254.1"),
            makeInterface("en6", index: 8, ip: "192.168.22.2", mask: "127.255.255.0"),
            makeInterface("en7", index: 9, ip: "192.168.30.2", mask: "255.0.0.0"),
            makeInterface("en8", index: 10, ip: "172.16.5.10", mask: "255.0.0.0"),
            makeInterface("en9", index: 11, ip: "172.15.255.254", mask: "255.255.255.0"),
            makeInterface("en10", index: 12, ip: "172.32.0.1", mask: "255.255.255.0"),
            makeInterface("en11", index: 0, ip: "192.168.1.42", mask: "255.255.255.0"),
            makeInterface("en12", index: 14, ip: "172.16.4.10", mask: "255.255.255.0"),
            makeInterface("en12", index: 14, ip: "172.16.4.11", mask: "255.255.255.0"),
            makeInterface("en13", index: 15, ip: "192.168.1.41", mask: "255.255.255.252"),
            makeInterface("en14", index: 16, ip: "10.0.0.5", mask: "255.0.0.0")
        ])

        #expect(targets == [
            WakeOnLANInterfaceTarget(interfaceIndex: 14, broadcastAddresses: ["172.16.4.255", "255.255.255.255"]),
            WakeOnLANInterfaceTarget(interfaceIndex: 15, broadcastAddresses: ["192.168.1.43", "255.255.255.255"]),
            WakeOnLANInterfaceTarget(interfaceIndex: 16, broadcastAddresses: ["10.255.255.255", "255.255.255.255"])
        ])
    }

    @Test(
        "UDP broadcaster sets IP_TTL=1 and IP_BOUND_IF per interface [control:wake-on-lan-bound-socket]"
    )
    func udpBroadcasterPinsEachInterfaceWithTTL1BeforeSending() throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let packet = WakeOnLANPacket.buildMagicPacket(for: mac)
        let recorder = RecordingSocketOperations()

        let targets = [
            WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255", "255.255.255.255"]),
            WakeOnLANInterfaceTarget(interfaceIndex: 9, broadcastAddresses: ["10.20.255.255", "255.255.255.255"])
        ]
        try UDPWakeOnLANBroadcaster.send(packet: packet, to: targets, port: 9, operations: recorder.operations)

        #expect(recorder.events() == [
            .open(fd: 100, domain: AF_INET, type: SOCK_DGRAM, proto: IPPROTO_UDP),
            .optionInt32(fd: 100, level: SOL_SOCKET, name: SO_BROADCAST, value: 1),
            .optionInt32(fd: 100, level: IPPROTO_IP, name: IP_TTL, value: 1),
            .optionUInt32(fd: 100, level: IPPROTO_IP, name: IP_BOUND_IF, value: 4),
            .send(fd: 100, target: "192.168.1.255", port: 9, byteCount: 102),
            .send(fd: 100, target: "255.255.255.255", port: 9, byteCount: 102),
            .close(fd: 100),
            .open(fd: 101, domain: AF_INET, type: SOCK_DGRAM, proto: IPPROTO_UDP),
            .optionInt32(fd: 101, level: SOL_SOCKET, name: SO_BROADCAST, value: 1),
            .optionInt32(fd: 101, level: IPPROTO_IP, name: IP_TTL, value: 1),
            .optionUInt32(fd: 101, level: IPPROTO_IP, name: IP_BOUND_IF, value: 9),
            .send(fd: 101, target: "10.20.255.255", port: 9, byteCount: 102),
            .send(fd: 101, target: "255.255.255.255", port: 9, byteCount: 102),
            .close(fd: 101)
        ])
    }

    @Test("UDP broadcaster aborts with 0 datagrams when IP_BOUND_IF, IP_TTL, or interfaceIndex fails")
    func udpBroadcasterFailsClosedWhenBindOrTTLFails() throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let packet = WakeOnLANPacket.buildMagicPacket(for: mac)

        let bindFailRecorder = RecordingSocketOperations(failOption: IP_BOUND_IF, errorCode: ENXIO)
        #expect(throws: WakeOnLANBroadcastError.networkUnavailable) {
            try UDPWakeOnLANBroadcaster.send(
                packet: packet,
                to: [WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])],
                port: 9,
                operations: bindFailRecorder.operations
            )
        }
        #expect(bindFailRecorder.events() == [
            .open(fd: 100, domain: AF_INET, type: SOCK_DGRAM, proto: IPPROTO_UDP),
            .optionInt32(fd: 100, level: SOL_SOCKET, name: SO_BROADCAST, value: 1),
            .optionInt32(fd: 100, level: IPPROTO_IP, name: IP_TTL, value: 1),
            .optionUInt32(fd: 100, level: IPPROTO_IP, name: IP_BOUND_IF, value: 4),
            .close(fd: 100)
        ])

        let ttlFailRecorder = RecordingSocketOperations(failOption: IP_TTL, errorCode: EPERM)
        #expect(throws: WakeOnLANBroadcastError.permissionDenied) {
            try UDPWakeOnLANBroadcaster.send(
                packet: packet,
                to: [WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])],
                port: 9,
                operations: ttlFailRecorder.operations
            )
        }
        #expect(ttlFailRecorder.sendCount() == 0)
        #expect(ttlFailRecorder.closeCount() == 1)

        let zeroIndexRecorder = RecordingSocketOperations()
        #expect(throws: WakeOnLANBroadcastError.networkUnavailable) {
            try UDPWakeOnLANBroadcaster.send(
                packet: packet,
                to: [WakeOnLANInterfaceTarget(interfaceIndex: 0, broadcastAddresses: ["192.168.1.255"])],
                port: 9,
                operations: zeroIndexRecorder.operations
            )
        }
        #expect(zeroIndexRecorder.events().isEmpty)
    }

    @Test("System WakeOnLANSocketOperations applies SO_BROADCAST, IP_TTL=1, and IP_BOUND_IF on a Darwin UDP socket")
    func systemSocketOperationsMatchDarwinKernelABI() {
        let loopbackIndex = if_nametoindex("lo0")
        #expect(loopbackIndex > 0)
        let fd: Int32
        switch WakeOnLANSocketOperations.system.createSocket(AF_INET, SOCK_DGRAM, IPPROTO_UDP) {
        case let .opened(created):
            fd = created
        case let .failed(code):
            Issue.record("Failed to open UDP socket: errno \(code)")
            return
        }
        defer { WakeOnLANSocketOperations.system.closeSocket(fd) }

        let oneBytes = withUnsafeBytes(of: Int32(1)) { Data($0) }
        let ifBytes = withUnsafeBytes(of: loopbackIndex) { Data($0) }
        #expect(WakeOnLANSocketOperations.system.setSocketOption(fd, SOL_SOCKET, SO_BROADCAST, oneBytes) == 0)
        #expect(WakeOnLANSocketOperations.system.setSocketOption(fd, IPPROTO_IP, IP_TTL, oneBytes) == 0)
        #expect(WakeOnLANSocketOperations.system.setSocketOption(fd, IPPROTO_IP, IP_BOUND_IF, ifBytes) == 0)

        var readTTL: Int32 = 0
        var ttlSize = socklen_t(MemoryLayout<Int32>.size)
        #expect(Darwin.getsockopt(fd, IPPROTO_IP, IP_TTL, &readTTL, &ttlSize) == 0)
        #expect(readTTL == 1)

        var readIfIndex: UInt32 = 0
        var ifSize = socklen_t(MemoryLayout<UInt32>.size)
        #expect(Darwin.getsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &readIfIndex, &ifSize) == 0)
        #expect(readIfIndex == loopbackIndex)
    }

    @Test(
        "Local network or target drop between bursts sends 0 burst-2 packets [control:wake-on-lan-burst-recheck]"
    )
    func localNetworkOrTargetDropBetweenBurstsAbortsBurst2() async throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let en0Target = WakeOnLANInterfaceTarget(
            interfaceIndex: 4,
            broadcastAddresses: ["192.168.1.255", "255.255.255.255"]
        )

        let localNetworkUp = Mutex(true)
        let flagDropSends = Mutex(0)
        let flagDropClient = WakeOnLANClient(
            broadcastTargets: { [en0Target] },
            sendBroadcast: { _, _, _ in flagDropSends.withLock { $0 += 1 } },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ throws(NetworkAdapterError) in
                localNetworkUp.withLock { $0 = false }
                throw .requestTimedOut
            },
            sleep: { _ in },
            maxProbeAttempts: 3
        )
        let flagDropOutcome = await flagDropClient.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoute: lanRoute,
            hostPublicKey: hostKey,
            hasLocalNetwork: { localNetworkUp.withLock { $0 } },
            entitlementStatus: .granted,
            burstCount: 3,
            probeIntervalSeconds: 0.01
        ))
        #expect(flagDropOutcome == .failure(.notOnLocalNetwork))
        #expect(flagDropSends.withLock { $0 } == 1)

        let liveTargets = Mutex([en0Target])
        let targetDropSends = Mutex(0)
        let targetDropClient = WakeOnLANClient(
            broadcastTargets: { liveTargets.withLock { $0 } },
            sendBroadcast: { _, _, _ in targetDropSends.withLock { $0 += 1 } },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ throws(NetworkAdapterError) in
                liveTargets.withLock { $0 = [] }
                throw .requestTimedOut
            },
            sleep: { _ in },
            maxProbeAttempts: 3
        )
        let targetDropOutcome = await targetDropClient.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoute: lanRoute,
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted,
            burstCount: 3,
            probeIntervalSeconds: 0.01
        ))
        #expect(targetDropOutcome == .failure(.notOnLocalNetwork))
        #expect(targetDropSends.withLock { $0 } == 1)
    }

    @Test("Burst 2 recomputes live bound interface targets after LAN interface change")
    func burst2RecomputesLiveBoundTargetsAfterInterfaceChange() async throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let en0Target = WakeOnLANInterfaceTarget(
            interfaceIndex: 4,
            broadcastAddresses: ["192.168.1.255", "255.255.255.255"]
        )
        let en5Target = WakeOnLANInterfaceTarget(
            interfaceIndex: 9,
            broadcastAddresses: ["10.20.255.255", "255.255.255.255"]
        )
        let roamingTargets = Mutex([en0Target])
        let recordedBurstTargets = Mutex<[[WakeOnLANInterfaceTarget]]>([])
        let probeCalls = Mutex(0)
        let roamingClient = WakeOnLANClient(
            broadcastTargets: { roamingTargets.withLock { $0 } },
            sendBroadcast: { _, targets, _ in
                recordedBurstTargets.withLock { $0.append(targets) }
            },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ throws(NetworkAdapterError) in
                let count = probeCalls.withLock { current -> Int in
                    current += 1
                    return current
                }
                if count == 1 {
                    roamingTargets.withLock { $0 = [en5Target] }
                    throw .requestTimedOut
                }
            },
            sleep: { _ in },
            maxProbeAttempts: 3
        )
        let roamingOutcome = await roamingClient.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoute: lanRoute,
            hostPublicKey: hostKey,
            hasLocalNetwork: { true },
            entitlementStatus: .granted,
            burstCount: 3,
            probeIntervalSeconds: 0.01
        ))
        #expect(roamingOutcome == .success(WakeOnLANReady(route: lanRoute, broadcastsSent: 2, probeAttempts: 2)))
        #expect(recordedBurstTargets.withLock { $0 } == [[en0Target], [en5Target]])
    }

    private func makeInterface(
        _ name: String,
        index: UInt32,
        ip: String,
        mask: String
    ) -> LocalIPv4BroadcastInterface {
        LocalIPv4BroadcastInterface(
            interfaceName: name,
            interfaceIndex: index,
            ipv4Address: ip,
            netmask: mask,
            isLoopback: false,
            isUpAndRunning: true,
            isBroadcastCapable: true,
            isPointToPoint: false
        )
    }
}

extension WakeOnLANBoundSocketTests {
    @Test("Locking during hasLocalNetwork recheck sends 0 broadcasts")
    func authorizationLossDuringLocalNetworkCheckSendsZeroBroadcasts() async throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let en0Target = WakeOnLANInterfaceTarget(
            interfaceIndex: 4,
            broadcastAddresses: ["192.168.1.255", "255.255.255.255"]
        )
        let allowed = Mutex(true)
        let lanChecks = Mutex(0)
        let sends = Mutex(0)
        let client = WakeOnLANClient(
            broadcastTargets: { [en0Target] },
            sendBroadcast: { _, _, _ in sends.withLock { $0 += 1 } },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ in },
            sleep: { _ in }
        )
        let lockOutcome = await client.wakeHost(WakeOnLANRequest(
            macAddresses: [mac],
            lanRoute: lanRoute,
            hostPublicKey: hostKey,
            hasLocalNetwork: {
                let count = lanChecks.withLock { current -> Int in
                    current += 1
                    return current
                }
                if count == 2 {
                    allowed.withLock { $0 = false }
                }
                return true
            },
            entitlementStatus: .granted,
            canProceed: { allowed.withLock { $0 } }
        ))
        #expect(lockOutcome == .failure(.cancelled))
        #expect(sends.withLock { $0 } == 0)
    }

    @Test("Cancelling during hasLocalNetwork or target resolution sends 0 broadcasts")
    func cancellationBeforeSendSendsZeroBroadcasts() async throws {
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let en0Target = WakeOnLANInterfaceTarget(
            interfaceIndex: 4,
            broadcastAddresses: ["192.168.1.255", "255.255.255.255"]
        )
        let targetCalls = Mutex(0)
        let sends = Mutex(0)
        let client = WakeOnLANClient(
            broadcastTargets: {
                let count = targetCalls.withLock { current -> Int in
                    current += 1
                    return current
                }
                if count == 2 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                return [en0Target]
            },
            sendBroadcast: { _, _, _ in sends.withLock { $0 += 1 } },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ in },
            sleep: { _ in }
        )
        let task = Task {
            await client.wakeHost(WakeOnLANRequest(
                macAddresses: [mac],
                lanRoute: lanRoute,
                hostPublicKey: hostKey,
                hasLocalNetwork: { true },
                entitlementStatus: .granted
            ))
        }
        #expect(await task.value == .failure(.cancelled))
        #expect(sends.withLock { $0 } == 0)
    }
}

private enum RecordedSocketEvent: Equatable, Sendable {
    case open(fd: Int32, domain: Int32, type: Int32, proto: Int32)
    case optionInt32(fd: Int32, level: Int32, name: Int32, value: Int32)
    case optionUInt32(fd: Int32, level: Int32, name: Int32, value: UInt32)
    case send(fd: Int32, target: String, port: UInt16, byteCount: Int)
    case close(fd: Int32)
}

private final class RecordingSocketOperations: Sendable {
    private struct State {
        var nextFD: Int32 = 100
        var events: [RecordedSocketEvent] = []
    }

    private let state = Mutex(State())
    private let failOption: Int32?
    private let errorCode: Int32

    init(failOption: Int32? = nil, errorCode: Int32 = 0) {
        self.failOption = failOption
        self.errorCode = errorCode
    }

    func events() -> [RecordedSocketEvent] {
        state.withLock(\.events)
    }

    func sendCount() -> Int {
        state.withLock { current in
            current.events.count { event in
                if case .send = event { return true }
                return false
            }
        }
    }

    func closeCount() -> Int {
        state.withLock { current in
            current.events.count { event in
                if case .close = event { return true }
                return false
            }
        }
    }

    var operations: WakeOnLANSocketOperations {
        WakeOnLANSocketOperations(
            createSocket: { domain, type, proto in
                let fd = self.state.withLock { current -> Int32 in
                    let assigned = current.nextFD
                    current.nextFD += 1
                    current.events.append(.open(fd: assigned, domain: domain, type: type, proto: proto))
                    return assigned
                }
                return .opened(fd)
            },
            setSocketOption: { fd, level, name, data in
                let event: RecordedSocketEvent = if level == IPPROTO_IP, name == IP_BOUND_IF {
                    .optionUInt32(fd: fd, level: level, name: name, value: Self.decodeUInt32(data))
                } else {
                    .optionInt32(fd: fd, level: level, name: name, value: Self.decodeInt32(data))
                }
                self.state.withLock { $0.events.append(event) }
                if self.failOption == name {
                    return self.errorCode
                }
                return 0
            },
            sendDatagram: { fd, packet, target, port in
                self.state.withLock {
                    $0.events.append(.send(fd: fd, target: target, port: port, byteCount: packet.count))
                }
                return .sent
            },
            closeSocket: { fd in
                self.state.withLock { $0.events.append(.close(fd: fd)) }
            }
        )
    }

    private static func decodeInt32(_ data: Data) -> Int32 {
        var value: Int32 = 0
        withUnsafeMutableBytes(of: &value) { dest in
            _ = data.copyBytes(to: dest)
        }
        return value
    }

    private static func decodeUInt32(_ data: Data) -> UInt32 {
        var value: UInt32 = 0
        withUnsafeMutableBytes(of: &value) { dest in
            _ = data.copyBytes(to: dest)
        }
        return value
    }
}
