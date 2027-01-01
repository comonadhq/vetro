import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Host Status Reading", .timeLimit(.minutes(1)))
@MainActor
struct HostStatusReadingTests {
    @Test("A Mac in View-Only with no Accessibility answers, and nothing else changes [control:host-status-answer]")
    func viewOnlyMacAnswers() async throws {
        let reading = try Self.reading()
        let mac = try StatusMac(reading: reading)
        try await mac.controller.startHosting(port: 0)
        await mac.controller.setViewOnly(true)
        #expect(try await mac.ask() == .reading(reading))
        #expect(mac.powerPort.lockCallCount() == 0)
        #expect(mac.powerPort.sleepCallCount() == 0)
        #expect(mac.controller.activeSessionID == nil)
        #expect(mac.controller.isViewOnly)
        await mac.controller.stopHosting()
    }

    @Test("A Mac that cannot read its disk says so and sends no false number [control:host-status-not-ready]")
    func missingReadingIsNoAnswer() async throws {
        let mac = try StatusMac(reading: nil)
        try await mac.controller.startHosting(port: 0)
        #expect(try await mac.ask() == .noAnswer)
        await mac.controller.stopHosting()
    }

    @Test("The reading of this Mac has a real disk, real memory and the load of the last moment")
    func systemReading() async throws {
        let reading = try #require(await SystemHostResourceSampler.readStatus(pause: .milliseconds(50)))
        #expect(reading.diskTotalBytes > 1_000_000_000)
        #expect(reading.diskAvailableBytes <= reading.diskTotalBytes)
        #expect(reading.memoryTotalBytes == ProcessInfo.processInfo.physicalMemory)
        #expect(reading.uptimeSeconds > 0)
    }

    private static func reading() throws -> HostResourceSnapshot {
        try HostResourceSnapshot(
            cpuUsagePermille: 120,
            memoryUsedBytes: 18,
            memoryAvailableBytes: 6,
            memoryTotalBytes: 24,
            diskAvailableBytes: 212,
            diskTotalBytes: 1000,
            uptimeSeconds: 7,
            battery: nil
        )
    }

    @MainActor
    private struct StatusMac {
        let hostKey = NoisePrivateKey()
        let phoneKey = NoisePrivateKey()
        let powerPort = StubHostPowerControlPort(lockSucceeds: true, canSleep: true, sleepSucceeds: true)
        let controller: HostSessionController

        init(reading: HostResourceSnapshot?) throws {
            let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
            controller = try HostSessionController(
                hostStaticKey: hostKey,
                hostName: "Studio Mac",
                enableBonjour: false,
                peerStore: InMemoryPeerStore(initialPeers: [
                    PairedPeer(id: "phone", name: "iPhone", publicKey: phoneKey.publicKey, pairedAtUnixSeconds: 1000)
                ]),
                captureSource: StubDisplayCaptureSource(displays: [display]),
                encoderFactory: instantEncoder,
                inputInjector: StubHIDInjector(),
                accessibilityChecker: StubAccessibilityChecker(trusted: false),
                screenRecordingChecker: StubScreenRecordingChecker(granted: true),
                displayBoundsResolver: { _ in .defaultBounds },
                tailnetSettings: makeIsolatedHostTailnetSettings(),
                powerServices: HostPowerServices(
                    assertionPort: RecordingPowerAssertionPort(),
                    powerControlPort: powerPort,
                    statusReading: { reading }
                )
            )
        }

        func ask() async throws -> HostStatusAnswer {
            let port = try #require(controller.listeningPort)
            return await HostStatusClient(
                clientStaticKey: phoneKey,
                hostAddressResolver: { [$0] },
                tailnetDialEndpoint: { _ in nil },
                cloudflareAuthProvider: { _ in .none }
            ).readStatus(
                routes: [.localNetwork(host: "127.0.0.1", port: port)],
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 5
            )
        }
    }
}
