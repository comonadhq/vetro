import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Security
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Biometric Unlock Security Boundaries")
@MainActor
struct HostBiometricUnlockSecurityTests {
    @Test("Replay, expired nonce, wrong nonce, and 3-per-60s rate limit refuse with 0 keys")
    func replayExpiryMismatchAndRateLimitBoundaries() async throws {
        let secret = "Rate-Limit-Secret!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        let expiredID = UUID()
        let expiredChallenge = try await harness.requestChallenge(requestID: expiredID)
        harness.clockBox.advance(by: 31)
        let expiredApproval = try UnlockApprovalPayload(
            requestID: expiredID,
            challengeID: expiredChallenge.challengeID,
            nonce: expiredChallenge.nonce,
            biometricOutcome: .authenticated
        )
        let expiredResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(expiredApproval))
        #expect(expiredResult == UnlockResultPayload(requestID: expiredID, status: .refusedExpiredOrReplay))
        #expect(harness.injector.count() == 0)

        let badNonceID = UUID()
        let badNonceChallenge = try await harness.requestChallenge(requestID: badNonceID)
        var flippedNonce = badNonceChallenge.nonce
        flippedNonce[0] ^= 0xFF
        let badNonceApproval = try UnlockApprovalPayload(
            requestID: badNonceID,
            challengeID: badNonceChallenge.challengeID,
            nonce: flippedNonce,
            biometricOutcome: .authenticated
        )
        let badNonceResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(badNonceApproval))
        #expect(badNonceResult == UnlockResultPayload(requestID: badNonceID, status: .refusedExpiredOrReplay))
        #expect(harness.injector.count() == 0)

        for _ in 0 ..< 3 {
            let attemptID = UUID()
            let challenge = try await harness.requestChallenge(requestID: attemptID)
            let approval = try UnlockApprovalPayload(
                requestID: attemptID,
                challengeID: challenge.challengeID,
                nonce: challenge.nonce,
                biometricOutcome: .failed
            )
            let result = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(approval))
            #expect(result == UnlockResultPayload(requestID: attemptID, status: .refusedBiometryFailed))
        }

        let fourthID = UUID()
        let rateLimited = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: fourthID))
        #expect(rateLimited == UnlockResultPayload(requestID: fourthID, status: .refusedRateLimited))
        #expect(harness.injector.count() == 0)

        harness.clockBox.advance(by: 60)
        let afterWindowID = UUID()
        let renewedChallenge = try await harness.requestChallenge(requestID: afterWindowID)
        #expect(renewedChallenge.requestID == afterWindowID)
    }

    @Test("View-only, untrusted Accessibility, unlocked screen, and Keychain outage refuse with 0 keys")
    func runtimeGateRefusalsTypeZeroKeys() async throws {
        let secret = "Gate-Refusal-Secret!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        await harness.controller.setViewOnly(true)
        let viewOnlyID = UUID()
        let viewOnlyResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: viewOnlyID))
        #expect(viewOnlyResult == UnlockResultPayload(requestID: viewOnlyID, status: .refusedViewOnly))
        await harness.controller.setViewOnly(false)

        harness.powerPort.setScreenLocked(false)
        let unlockedID = UUID()
        let unlockedResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: unlockedID))
        #expect(unlockedResult == UnlockResultPayload(requestID: unlockedID, status: .refusedNotLocked))
        harness.powerPort.setScreenLocked(true)

        harness.accessibilityChecker.setTrusted(false)
        let noAccessID = UUID()
        let noAccessResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: noAccessID))
        #expect(noAccessResult == UnlockResultPayload(requestID: noAccessID, status: .refusedAccessibilityDenied))
        harness.accessibilityChecker.setTrusted(true)
        await harness.controller.recheckPermissions()
        await harness.controller.setViewOnly(false)

        harness.passwordStore.setLoadError(.keychainUnavailable("login keychain locked"))
        let keychainID = UUID()
        let keychainResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: keychainID))
        #expect(keychainResult == UnlockResultPayload(requestID: keychainID, status: .failedKeychainUnavailable))
        #expect(harness.injector.count() == 0)
    }

    @Test("HostUnlockPasswordStore writes AfterFirstUnlockThisDeviceOnly when Data Protection Keychain is active")
    func passwordStoreUsesAfterFirstUnlockAttribute() throws {
        let capturedAccessibility = Mutex<String?>(nil)
        let operations = SecurityKeychainOperations(
            copyMatching: { _, _ in SecurityKeychainOperations.statusItemNotFound },
            update: { _, attributes in
                if let dict = attributes as? [String: Any],
                   let value = dict[kSecAttrAccessible as String] as? String {
                    capturedAccessibility.withLock { $0 = value }
                }
                return SecurityKeychainOperations.statusItemNotFound
            },
            add: { attributes, _ in
                if let dict = attributes as? [String: Any],
                   let value = dict[kSecAttrAccessible as String] as? String {
                    capturedAccessibility.withLock { $0 = value }
                }
                return SecurityKeychainOperations.statusSuccess
            },
            delete: { _ in SecurityKeychainOperations.statusSuccess }
        )
        let backend = SystemKeychainRecordBackend(
            useDataProtectionKeychain: true,
            environment: [:],
            processEnvironment: [:],
            operations: operations
        )
        let store = HostUnlockPasswordStore(backend: backend)
        try store.savePassword("LocalMacSecret!")
        #expect(capturedAccessibility.withLock { $0 } == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
    }
}

final class MutableTestClockBox: @unchecked Sendable {
    private let current = Mutex<Int64>(1_800_000_000)
    func now() -> Int64 { current.withLock { $0 } }
    func advance(by seconds: Int64) { current.withLock { $0 += seconds } }
}

final class UnlockTestPowerPort: HostPowerControlPort {
    private struct State {
        var locked: Bool
        var wakeCalls = 0
    }

    private let state: Mutex<State>
    init(initialLocked: Bool) { state = Mutex(State(locked: initialLocked)) }
    func setScreenLocked(_ locked: Bool) { state.withLock { $0.locked = locked } }
    func wakeCallCount() -> Int { state.withLock(\.wakeCalls) }
    func lockScreen() -> Bool { state.withLock { $0.locked = true }
        return true
    }

    func isScreenLocked() -> Bool { state.withLock(\.locked) }
    func wakeDisplayForUnlock() -> Bool { state.withLock { $0.wakeCalls += 1 }
        return true
    }

    func canSleepSystem() -> Bool { true }
    func sleepSystem() -> Bool { true }
}

final class UnlockVerifyingHIDInjector: HIDEventInjector, @unchecked Sendable {
    private struct State {
        var actions: [InjectedHIDAction] = []
        var typedBuffer = ""
    }

    private let state = Mutex<State>(State())
    private let expectedPassword: String?
    private let onMatchedReturn: @Sendable () -> Void

    init(expectedPassword: String?, onMatchedReturn: @escaping @Sendable () -> Void) {
        self.expectedPassword = expectedPassword
        self.onMatchedReturn = onMatchedReturn
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        let shouldUnlock = state.withLock { current -> Bool in
            current.actions.append(action)
            switch action {
            case let .unicodeText(text):
                current.typedBuffer.append(text)
                return false
            case let .key(scancode, isDown, _) where scancode == HostUnlockPasswordTyper.returnKeyScancode && !isDown:
                let matched = expectedPassword != nil && current.typedBuffer == expectedPassword
                current.typedBuffer = ""
                return matched
            default:
                return false
            }
        }
        if shouldUnlock {
            onMatchedReturn()
        }
    }

    func count() -> Int {
        state.withLock { $0.actions.count }
    }

    func recordedActions() -> [InjectedHIDAction] {
        state.withLock { $0.actions }
    }
}

actor CountingDisplayCaptureSource: DisplayCaptureSource {
    private let displays: [DisplayDescriptor]
    private var starts = 0

    init(displays: [DisplayDescriptor]) {
        self.displays = displays
    }

    func startCallCount() -> Int {
        starts
    }

    func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
        displays
    }

    func startCapture(
        streamID _: UUID,
        displayID: UInt32,
        configuration _: VideoEncoderConfiguration,
        onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
    ) async throws(CaptureError) {
        guard displays.contains(where: { $0.id == displayID }) else {
            throw .displayNotFound(displayID)
        }
        starts += 1
    }

    func stopCapture(streamID _: UUID?) async {}
}

final class MutableAccessibilityChecker: AccessibilityPermissionChecking, @unchecked Sendable {
    private let trusted: Mutex<Bool>

    init(trusted: Bool) {
        self.trusted = Mutex(trusted)
    }

    func setTrusted(_ value: Bool) {
        trusted.withLock { $0 = value }
    }

    func isAccessibilityTrusted() -> Bool {
        trusted.withLock { $0 }
    }
}

private struct HarnessControllerDeps {
    let captureSource: CountingDisplayCaptureSource
    let injector: UnlockVerifyingHIDInjector
    let accessibilityChecker: MutableAccessibilityChecker
    let powerPort: UnlockTestPowerPort
    let auditLog: HostAuditLog
    let passwordStore: InMemoryHostUnlockPasswordStore
    let clockBox: MutableTestClockBox
}

private struct BiometricUnlockHarnessParts {
    let controller: HostSessionController
    let client: ClientQuicTransport
    let powerPort: UnlockTestPowerPort
    let injector: UnlockVerifyingHIDInjector
    let captureSource: CountingDisplayCaptureSource
    let accessibilityChecker: MutableAccessibilityChecker
    let passwordStore: InMemoryHostUnlockPasswordStore
    let auditLog: HostAuditLog
    let auditDir: URL
    let clockBox: MutableTestClockBox
}

@MainActor
final class BiometricUnlockTestHarness {
    let controller: HostSessionController
    let client: ClientQuicTransport
    let powerPort: UnlockTestPowerPort
    let injector: UnlockVerifyingHIDInjector
    let captureSource: CountingDisplayCaptureSource
    let accessibilityChecker: MutableAccessibilityChecker
    let passwordStore: InMemoryHostUnlockPasswordStore
    let auditLog: HostAuditLog
    let auditDir: URL
    let clockBox: MutableTestClockBox

    private var wirePayloads: [Data] = []
    private var pendingMessages: [ControlMessage] = []

    private init(_ parts: BiometricUnlockHarnessParts) {
        controller = parts.controller
        client = parts.client
        powerPort = parts.powerPort
        injector = parts.injector
        captureSource = parts.captureSource
        accessibilityChecker = parts.accessibilityChecker
        passwordStore = parts.passwordStore
        auditLog = parts.auditLog
        auditDir = parts.auditDir
        clockBox = parts.clockBox
    }

    static func start(
        initialScreenLocked: Bool,
        expectedPasswordToUnlock: String?,
        extraPeers: [PairedPeer] = []
    ) async throws -> BiometricUnlockTestHarness {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let clockBox = MutableTestClockBox()
        let powerPort = UnlockTestPowerPort(initialLocked: initialScreenLocked)
        let injector = UnlockVerifyingHIDInjector(expectedPassword: expectedPasswordToUnlock) {
            powerPort.setScreenLocked(false)
        }
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let captureSource = CountingDisplayCaptureSource(displays: [display])
        let accessibilityChecker = MutableAccessibilityChecker(trusted: true)
        let passwordStore = InMemoryHostUnlockPasswordStore()
        let auditDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-unlock-audit-\(UUID().uuidString)", isDirectory: true)
        let auditLog = HostAuditLog(directoryURL: auditDir)
        let primaryPeer = PairedPeer(
            id: "peer-primary",
            name: "Owner iPhone",
            publicKey: clientKey.publicKey,
            pairedAtUnixSeconds: 1000
        )
        let controller = try makeHarnessController(
            hostKey: hostKey,
            peers: [primaryPeer] + extraPeers,
            parts: HarnessControllerDeps(
                captureSource: captureSource,
                injector: injector,
                accessibilityChecker: accessibilityChecker,
                powerPort: powerPort,
                auditLog: auditLog,
                passwordStore: passwordStore,
                clockBox: clockBox
            )
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let helloBytes = try ControlMessage.hello(
            HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: helloBytes))
        return BiometricUnlockTestHarness(BiometricUnlockHarnessParts(
            controller: controller,
            client: client,
            powerPort: powerPort,
            injector: injector,
            captureSource: captureSource,
            accessibilityChecker: accessibilityChecker,
            passwordStore: passwordStore,
            auditLog: auditLog,
            auditDir: auditDir,
            clockBox: clockBox
        ))
    }

    private static func makeHarnessController(
        hostKey: NoisePrivateKey,
        peers: [PairedPeer],
        parts: HarnessControllerDeps
    ) throws -> HostSessionController {
        try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: peers),
            captureSource: parts.captureSource,
            inputInjector: parts.injector,
            accessibilityChecker: parts.accessibilityChecker,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            clock: { parts.clockBox.now() },
            powerServices: HostPowerServices(powerControlPort: parts.powerPort),
            careServices: HostCareServices(auditLog: parts.auditLog),
            unlockServices: HostUnlockServices(
                passwordStore: parts.passwordStore,
                settings: .inMemory(),
                screenLockObserver: InertScreenLockObserver(),
                wakeSettleDelay: .zero,
                unlockPollInterval: .zero,
                unlockPollAttempts: 3
            ),
            localProtocolFeatures: .v1Baseline
        )
    }

    func stop() async {
        await client.close()
        await controller.stopHosting()
        try? FileManager.default.removeItem(at: auditDir)
    }

    func capturedWirePayloads() -> [Data] {
        wirePayloads
    }

    func awaitLockState() async throws -> HostLockStatePayload {
        for _ in 0 ..< 12 {
            let message = try await nextControlMessage()
            if case let .hostLockState(state) = message {
                return state
            }
        }
        Issue.record("Timed out waiting for hostLockState")
        return HostLockStatePayload(
            isScreenLocked: false,
            isRemoteUnlockEnabled: false,
            isRemoteUnlockConfigured: false
        )
    }

    func requestChallenge(requestID: UUID) async throws -> UnlockChallengePayload {
        let encoded = try ControlMessage.requestUnlockChallenge(requestID: requestID).encode()
        wirePayloads.append(encoded)
        try await client.sendFrame(WireFrame(channel: .control, payload: encoded))
        for _ in 0 ..< 12 {
            let message = try await nextControlMessage()
            if case let .unlockChallenge(challenge) = message, challenge.requestID == requestID {
                return challenge
            }
        }
        throw ProtocolError.truncatedFrame
    }

    func sendAndAwaitUnlockResult(_ outgoing: ControlMessage) async throws -> UnlockResultPayload {
        let encoded = try outgoing.encode()
        wirePayloads.append(encoded)
        try await client.sendFrame(WireFrame(channel: .control, payload: encoded))
        for _ in 0 ..< 12 {
            let message = try await nextControlMessage()
            if case let .unlockResult(result) = message {
                return result
            }
        }
        Issue.record("Timed out waiting for unlockResult")
        return UnlockResultPayload(requestID: UUID(), status: .failedUnlockDidNotClear)
    }

    private func nextControlMessage() async throws -> ControlMessage {
        if !pendingMessages.isEmpty {
            return pendingMessages.removeFirst()
        }
        while true {
            let frame = try await client.receiveFrame()
            wirePayloads.append(frame.payload)
            if frame.channel == .control {
                return try ControlMessage.decode(frame.payload)
            }
        }
    }
}
