import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@MainActor
private struct SoundPhone {
    let store: WorkspaceStore
    let transport: ProductivityTransportDouble
    let sink: RecordingAudioSink
    let leaseClock: ClientManualClock
    let pasteboard: FakeClientPasteboard

    static func start(
        lock: FaceIDLockController = privacyLock(isOn: false),
        hasSound: Bool = true
    ) async throws -> Self {
        let transport = ProductivityTransportDouble(hostInputEnabled: true)
        let sink = RecordingAudioSink()
        let leaseClock = ClientManualClock()
        let pasteboard = FakeClientPasteboard()
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:7443"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            videoRenderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()),
            faceIDLockController: lock,
            enableBonjour: false,
            transportFactory: { _ in transport },
            audioController: ClientAudioController(decoder: StubAudioDecoder(), sink: sink),
            productivityConfig: ClientProductivityConfiguration(
                audioLeaseInterval: .milliseconds(1500),
                audioClock: leaseClock,
                pasteboard: pasteboard
            )
        )
        store.privacy.cover = .strong
        await store.loadPairedHosts()
        try await store.connect(to: record)
        try await waitForClientCondition(label: "the Session") { store.connectionState.isConnected }
        if hasSound {
            await store.setAudioEnabled(true)
        }
        return Self(store: store, transport: transport, sink: sink, leaseClock: leaseClock, pasteboard: pasteboard)
    }

    func activities() async -> [ClientActivity] {
        await transport.sentControls.compactMap { if case let .clientActivity(activity) = $0 { activity } else { nil } }
    }

    func clipboardChoices() async -> [ControlMessage] {
        await transport.sentControls.filter { if case .setClipboardSync = $0 { true } else { false } }
    }

    func deliverSound(_ sequence: UInt64) async throws {
        let packet = try AudioFramePacket(
            sequence: sequence,
            timestampUs: sequence * 20000,
            codec: .opus,
            sampleRateHz: 48000,
            channelCount: 2,
            payload: Data([0x01, 0x02, 0x03, 0x04])
        )
        try await transport.deliverInbound(WireFrame(channel: .audio, payload: packet.encode()))
    }

    func waitForEarlierFrames(_ timestamp: UInt64) async throws {
        try await transport.deliverPing(timestampMs: timestamp)
        try await waitForClientCondition(label: "the answer to a ping") {
            await transport.sentControls.contains(.pong(timestampMs: timestamp))
        }
    }
}

@MainActor
@Suite("An interruption of iOS keeps the sound of the Mac", .serialized, .timeLimit(.minutes(1)))
struct ClientAudioInterruptionTests {
    @Test("An inactive moment keeps the sound, and the background mutes it at once [control:client-audio-interruption]")
    func interruptionKeepsTheSound() async throws {
        let phone = try await SoundPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test done") } }
        try await phone.deliverSound(1)
        try await waitForClientCondition(label: "the first sound") { phone.sink.playedBufferCount == 1 }
        let stops = phone.sink.stopAndDiscardCount

        await phone.store.handleScenePhaseChange(.inactive)
        try await phone.deliverSound(2)
        try await waitForClientCondition(label: "the sound of the interruption") { phone.sink.playedBufferCount == 2 }

        #expect(phone.sink.stopAndDiscardCount == stops)
        #expect(await !phone.activities().contains(.background))
        let renewals = await phone.activities().count
        try await waitForClientCondition(label: "the next renewal") { phone.leaseClock.pendingSleeperCount == 1 }
        phone.leaseClock.advance(by: .milliseconds(1600))
        try await waitForClientCondition(label: "a renewal of the sound") {
            await phone.activities().count > renewals
        }
        #expect(await phone.activities().last == .foreground)

        let task = phone.store.applyScenePhaseChangeSynchronously(.background)
        #expect(phone.sink.stopAndDiscardCount > stops)
        await task?.value
        #expect(await phone.activities().last == .background)
        try await phone.deliverSound(3)
        try await phone.waitForEarlierFrames(901)
        #expect(phone.sink.playedBufferCount == 2)
    }

    @Test("A lock mutes the sound until the unlock [control:client-audio-interruption-lock]", arguments: [true, false])
    func lockMutesTheSound(inBackground: Bool) async throws {
        let clock = InterruptionClock()
        let lock = privacyLock(clock: clock, isOn: false)
        let phone = try await SoundPhone.start(lock: lock)
        defer { Task { await phone.store.disconnect(reason: "test done") } }
        #expect(lock.enableLock())

        await phone.store.handleScenePhaseChange(.inactive)
        if inBackground {
            await phone.store.handleScenePhaseChange(.background)
        } else {
            clock.pass(.seconds(61))
        }
        await phone.store.handleScenePhaseChange(.active)

        #expect(lock.isLocked)
        try await phone.deliverSound(1)
        try await phone.waitForEarlierFrames(902)
        #expect(phone.sink.playedBufferCount == 0)
        #expect(await phone.activities().last == .privacyLocked)

        #expect(await phone.store.unlockWithFaceID())
        try await phone.deliverSound(2)
        try await waitForClientCondition(label: "the sound after the unlock") { phone.sink.playedBufferCount == 1 }
        #expect(await phone.activities().last == .foreground)
    }

    @Test("An inactive phone takes no copy of the Mac [control:client-audio-interruption-clipboard]")
    func interruptionStopsTheClipboard() async throws {
        let phone = try await SoundPhone.start()
        defer { Task { await phone.store.disconnect(reason: "test done") } }
        await phone.store.setClipboardSyncEnabled(true)

        await phone.store.handleScenePhaseChange(.inactive)
        let copy = ControlMessage.clipboardFromHost(generation: 1, revision: 1, text: "a private copy")
        try await phone.transport.deliverInbound(WireFrame(channel: .control, payload: copy.encode()))
        try await phone.waitForEarlierFrames(903)
        #expect(phone.pasteboard.writeCount == 0)
        #expect(phone.store.droppedHostClipboardCount == 1)

        await phone.store.handleScenePhaseChange(.active)
        try await waitForClientCondition(label: "the clipboard after the return") {
            await phone.clipboardChoices().count == 3
        }
        #expect(await phone.clipboardChoices() == [
            .setClipboardSync(enabled: true, generation: 1),
            .setClipboardSync(enabled: false, generation: 2),
            .setClipboardSync(enabled: true, generation: 3)
        ])
    }

    @Test("With no sound, the Mac still hears that the phone is inactive [control:client-activity-no-audio]")
    func interruptionWithNoSoundIsTheBackground() async throws {
        let phone = try await SoundPhone.start(hasSound: false)
        defer { Task { await phone.store.disconnect(reason: "test done") } }
        await phone.store.setClipboardSyncEnabled(true)

        await phone.store.handleScenePhaseChange(.inactive)

        #expect(await phone.activities().last == .background)
        #expect(await phone.clipboardChoices() == [.setClipboardSync(enabled: true, generation: 1)])
    }
}
