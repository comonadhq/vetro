import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("The phone microphone on the Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostMicrophoneTests {
    private let call = MicrophoneListener(id: 1, name: "Call")

    @Test(
        "The voice reaches the device after the answer, and a stop on the Mac makes it silent [control:host-mic-voice]"
    )
    func voiceReachesTheDevice() async throws {
        let mac = try await MicrophoneMac.start()
        mac.device.listen([call])
        #expect(try await mac.nextList() == MicrophoneListeners(revision: 1, all: [call]))
        try await mac.speak(1)
        #expect(mac.device.log.isEmpty)
        try await mac.answer(isOn: true, revision: 1)
        #expect(mac.controller.isPhoneMicrophoneOn)
        try await mac.speak(2)
        while mac.device.log.count < 2 {
            try await mac.settle()
        }
        #expect(mac.device.log == ["open", "2"])

        mac.controller.stopPhoneMicrophone()
        #expect(!mac.controller.isPhoneMicrophoneOn)
        #expect(try await mac.nextList() == MicrophoneListeners(revision: 2, endsConsent: true, all: []))
        try await mac.speak(3)
        #expect(mac.device.log == ["open", "2", "close"])
    }

    @Test("In View-Only, no answer opens the device, and after it the phone asks again [control:host-mic-view-only]")
    func viewOnlyKeepsTheDeviceClosed() async throws {
        let mac = try await MicrophoneMac.start()
        mac.device.listen([call])
        _ = try await mac.nextList()
        await mac.controller.setViewOnly(true)
        #expect(try await mac.nextList() == MicrophoneListeners(revision: 2, endsConsent: true, all: []))
        for revision in UInt32(1) ... 2 {
            try await mac.answer(isOn: true, revision: revision)
        }
        #expect(mac.device.log.isEmpty)
        await mac.controller.setViewOnly(false)
        #expect(try await mac.nextList().all == [call])
    }

    @Test("While the phone reads nothing, the newest list waits and still ends the consent [control:host-mic-newest]")
    func newestListKeepsTheEnd() async throws {
        let mac = try await MicrophoneMac.start()
        try await withFullConnection(of: mac.harness) { isFull in
            mac.device.listen([call])
            #expect(await isFull())
            mac.controller.stopPhoneMicrophone()
            mac.device.listen([])
            mac.device.listen([call])
        }
        #expect(try await mac.nextList() == MicrophoneListeners(revision: 1, all: [call]))
        #expect(try await mac.nextList() == MicrophoneListeners(revision: 3, endsConsent: true, all: [call]))
    }

    @Test("Each end closes the device one time [control:host-mic-end]", arguments: End.allCases)
    private func eachEndClosesTheDevice(end: End) async throws {
        let mac = try await MicrophoneMac.start()
        mac.device.listen([call])
        _ = try await mac.nextList()
        try await mac.answer(isOn: true, revision: 1)
        switch end {
        case .noApp: mac.device.listen([])
        case .newApp: mac.device.listen([call, .others])
        case .phone: try await mac.answer(isOn: false, revision: 1)
        case .privacyLock:
            try await mac.harness.send(.clientActivity(.privacyLocked))
            try await mac.settle()
        case .viewOnly: await mac.controller.setViewOnly(true)
        case .session: await mac.controller.stopHosting()
        }
        #expect(!mac.controller.isPhoneMicrophoneOn)
        #expect(mac.device.log == ["open", "close"])
        #expect(mac.device.isObserved == (end != .session))
    }

    @Test(
        "A stop or a lock at the Mac ends the voice, and no name leaves until its end [control:host-mic-names]",
        arguments: Rest.allCases
    )
    private func noNameLeavesDuringARest(rest: Rest) async throws {
        let mac = try await MicrophoneMac.start()
        let diary = MicrophoneListener(id: 2, name: "Diary")
        mac.device.listen([call])
        _ = try await mac.nextList()
        try await mac.answer(isOn: true, revision: 1)
        await mac.start(rest)
        mac.device.listen([call, diary])
        for revision in UInt32(1) ... 2 {
            try await mac.answer(isOn: true, revision: revision)
        }
        #expect(mac.device.log == ["open", "close"])

        try await mac.end(rest)
        for _ in 0 ..< 50 where mac.lists.count < 3 {
            try await mac.settle()
        }
        #expect(mac.lists == [
            MicrophoneListeners(revision: 1, all: [call]),
            MicrophoneListeners(revision: 2, endsConsent: true, all: []),
            MicrophoneListeners(revision: 3, all: [call, diary])
        ])
        #expect(mac.device.log == ["open", "close"])
    }

    @Test("A list that waits loses its names when the Mac locks [control:host-mic-waiting]")
    func waitingListLosesItsNames() async throws {
        let mac = try await MicrophoneMac.start()
        try await withFullConnection(of: mac.harness) { isFull in
            try await mac.harness.send(.ping(timestampMs: 1))
            #expect(await isFull())
            mac.device.listen([call])
            mac.harness.powerPort.setScreenLocked(true)
        }
        #expect(try await mac.nextList() == MicrophoneListeners(revision: 1, endsConsent: true, all: []))
    }

    @Test("Without a device, the real start of the Mac app offers no feature to the phone [control:host-mic-offer]")
    func macOffersNothingWithoutADevice() async throws {
        let backend = StubIdentityKeychainBackend()
        let product = try withPrivateTestDefaults(prefix: "uk.co.comonad.vetro.host.microphone") { defaults in
            HostAppBootstrap.makeInitialController(
                environment: [:],
                liveDefaults: defaults,
                identityStore: HostIdentityStore(backend: backend),
                tailnetStateKeyStore: HostTailnetStateKeyStore(backend: backend),
                peerStore: KeychainPeerStore(backend: backend),
                revokeMarkStore: HostRevokeMarks(backend: backend),
                cloudflareConfigStore: HostCloudflareConfigStore(backend: backend)
            )
        }
        #expect(product.microphoneDevice == nil)
        #expect(!product.localProtocolFeatures.contains(.microphone))
        let ready = try await MicrophoneMac.start()
        #expect(ready.controller.localProtocolFeatures.contains(.microphone))
    }
}

private enum End: CaseIterable {
    case noApp
    case newApp
    case phone
    case privacyLock
    case viewOnly
    case session
}

private enum Rest: CaseIterable {
    case stop
    case lock
    case lockWithNoNotice
}

@MainActor
private final class FakeMicrophone: MicrophoneDemandObserving, VirtualMicrophoneFeeding {
    private(set) var log: [String] = []
    private var onChange: (@MainActor ([MicrophoneListener]) -> Void)?

    var isObserved: Bool {
        onChange != nil
    }

    func start(onChange: @escaping @MainActor ([MicrophoneListener]) -> Void) {
        self.onChange = onChange
    }

    func stop() {
        onChange = nil
    }

    func listen(_ listeners: [MicrophoneListener]) {
        onChange?(listeners)
    }

    func open() {
        log.append("open")
    }

    func play(_ packet: AudioFramePacket) {
        log.append(packet.payload.map(String.init).joined())
    }

    func close() {
        log.append("close")
    }
}

@MainActor
private struct MicrophoneMac {
    let harness: BiometricUnlockTestHarness
    let device: FakeMicrophone

    var controller: HostSessionController {
        harness.controller
    }

    static func start() async throws -> Self {
        let device = FakeMicrophone()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false,
            productivityServices: HostProductivityServices(
                microphone: HostMicrophoneDevice(demand: device, voice: device)
            )
        )
        let features = ProtocolFeatureSet.v1Baseline.union(.microphone)
        try await harness.send(.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features)))
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.send(.clientActivity(.foreground))
        let mac = Self(harness: harness, device: device)
        try await mac.settle()
        #expect(device.isObserved)
        return mac
    }

    func nextList() async throws -> MicrophoneListeners {
        try await harness.awaitMessage { message in
            if case let .device(.microphoneListeners(list)) = message { list } else { nil }
        }
    }

    var lists: [MicrophoneListeners] {
        harness.capturedWirePayloads().compactMap { payload in
            if case let .device(.microphoneListeners(list)) = try? ControlMessage.decode(payload) { list } else { nil }
        }
    }

    func start(_ rest: Rest) async {
        switch rest {
        case .stop:
            await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
            while controller.currentInputBlock != .sharingStopped {
                await Task.yield()
            }
        case .lock:
            harness.powerPort.setScreenLocked(true)
            await controller.handleObservedScreenLockChange(true)
        case .lockWithNoNotice:
            harness.powerPort.setScreenLocked(true)
        }
    }

    func end(_ rest: Rest) async throws {
        switch rest {
        case .stop:
            _ = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 1) }
        case .lock, .lockWithNoNotice:
            harness.powerPort.setScreenLocked(false)
            await controller.handleObservedScreenLockChange(false)
        }
    }

    func answer(isOn: Bool, revision: UInt32) async throws {
        try await harness.send(.device(.microphone(isOn: isOn, revision: revision)))
        try await settle()
    }

    func speak(_ byte: UInt8) async throws {
        let packet = try AudioFramePacket.voice(sequence: 0, timestampUs: 0, payload: Data([byte]))
        try await harness.client.sendFrame(WireFrame(channel: .audio, payload: packet.encode()))
        try await settle()
    }

    func settle() async throws {
        try await harness.send(.ping(timestampMs: 7))
        try await harness.awaitPong(timestampMs: 7)
    }
}
