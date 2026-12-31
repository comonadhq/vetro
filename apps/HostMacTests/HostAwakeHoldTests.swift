import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host stays awake while it has power")
@MainActor
struct HostAwakeHoldTests {
    @Test("Vetro holds the Mac awake only when all four facts are true [control:host-awake-rule]")
    func holdNeedsAllFourFacts() {
        for bits in 0 ..< 16 {
            let facts = HostAwakeFacts(
                isWanted: bits & 1 != 0,
                isSharing: bits & 2 != 0,
                hasDevice: bits & 4 != 0,
                hasPower: bits & 8 != 0
            )
            #expect(holdsMacAwake(facts) == (bits == 15), "\(facts)")
        }
    }

    @Test(
        "The hold follows the choice, the power, Sharing and the devices, and a quit ends it [control:host-awake-hold]"
    )
    func holdFollowsEachFact() async throws {
        let mac = try await AwakeMac.start()
        #expect(mac.port.names.isEmpty)

        mac.host.setStaysAwake(true)
        #expect(mac.port.names == [HostAwakeHold.assertionName])
        #expect(mac.port.kinds == [.systemIdleSleep])
        mac.host.updateAwakeHold()
        #expect(mac.port.names.count == 1)

        mac.power.hasPower = false
        #expect(mac.port.names.isEmpty)
        mac.power.hasPower = true
        #expect(mac.port.names.count == 1)

        await mac.host.turnSharingOff()
        #expect(mac.port.names.isEmpty)
        await mac.host.turnSharingOn()
        #expect(mac.port.names.count == 1)

        try await mac.peers.revokePeer(publicKey: mac.phone)
        await mac.host.reconcileSharing()
        #expect(mac.port.names.isEmpty)

        try await mac.pairAgain()
        await mac.host.reconcileSharing()
        #expect(mac.port.names.count == 1)
        await mac.host.shutdownForTermination()
        #expect(mac.port.names.isEmpty)
    }

    @Test("Only the power of a wall keeps the Mac awake [control:host-awake-power]")
    func onlyMainsPowerCounts() {
        #expect(["AC Power", "Battery Power", "UPS Power", "Off Line", ""].map(SystemPowerSourceObserver.isMains)
            == [true, false, false, false, false])
        #expect(HostPowerState(enableBonjour: true).source is SystemPowerSourceObserver)
        #expect(HostPowerState(enableBonjour: false).source is InertPowerSourceObserver)
    }

    @Test("The choice is off until a yes, and Vetro offers it one time [control:host-awake-offer]")
    func offerComesOneTime() async throws {
        let settings = HostSharingSettings.inMemory(wish: .on)
        let mac = try await AwakeMac.start(settings: settings)
        #expect(!settings.staysAwake)
        #expect(!mac.host.offersToStayAwake)
        mac.host.cloudflareState.activeRoute = .cloudflareNamedTunnel(hostname: "mac.example.com")
        #expect(mac.host.offersToStayAwake)

        mac.host.endOfferToStayAwake()

        #expect(!mac.host.offersToStayAwake)
        #expect(!settings.staysAwake)
        #expect(mac.port.names.isEmpty)
        #expect(HostSharingState(settings: settings).hasOfferedToStayAwake)
        mac.host.setStaysAwake(true)
        #expect(HostSharingState(settings: settings).staysAwake)
        await mac.host.shutdownForTermination()
    }
}

@MainActor
private struct AwakeMac {
    let host: HostSessionController
    let port: RecordingAssertionPort
    let power: InertPowerSourceObserver
    let peers: InMemoryPeerStore
    let phone: NoisePublicKey

    static func start(settings: HostSharingSettings = .inMemory(wish: .on)) async throws -> Self {
        let port = RecordingAssertionPort()
        let power = InertPowerSourceObserver(hasPower: true)
        let peers = InMemoryPeerStore()
        let host = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peers,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: .inMemory(),
            sharingSettings: settings,
            powerServices: HostPowerServices(assertionPort: port, powerSource: power)
        )
        let mac = Self(host: host, port: port, power: power, peers: peers, phone: NoisePrivateKey().publicKey)
        try await mac.pairAgain()
        await host.startManagingSharing(networkPaths: NoNetworkUpdates())
        return mac
    }

    func pairAgain() async throws {
        try await peers.savePeer(
            PairedPeer(id: "phone", name: "Alex iPhone", publicKey: phone, pairedAtUnixSeconds: 100)
        )
    }
}

private final class RecordingAssertionPort: PowerAssertionPort {
    private struct Assertion {
        let id: UInt32
        let kind: HostPowerAssertionKind
        let name: String
    }

    private let state = Mutex<(next: UInt32, open: [Assertion])>((1, []))

    var names: [String] {
        state.withLock { $0.open.map(\.name) }
    }

    var kinds: [HostPowerAssertionKind] {
        state.withLock { $0.open.map(\.kind) }
    }

    func createAssertion(kind: HostPowerAssertionKind, name: String) -> UInt32? {
        state.withLock { state in
            defer { state.next += 1 }
            state.open.append(Assertion(id: state.next, kind: kind, name: name))
            return state.next
        }
    }

    func releaseAssertion(id: UInt32) {
        state.withLock { state in state.open.removeAll { $0.id == id } }
    }
}
