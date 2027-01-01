import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import Synchronization
import TransportCore
@testable import NetworkAdapters
@testable import VetroHost

func makeSampleProvisionedTunnel(
    tunnelID: String,
    accountTag: String,
    secretByte: UInt8
) throws -> CloudflareProvisionedTunnel {
    let creds = try CloudflareTunnelCredentials(
        accountTag: accountTag,
        tunnelSecret: Data(repeating: secretByte, count: 32).base64EncodedString(),
        tunnelID: tunnelID
    )
    return CloudflareProvisionedTunnel(
        tunnelID: creds.tunnelID,
        tunnelName: "studio-mac-vetro",
        hostname: "studio-mac-vetro.example.com",
        zoneName: "example.com",
        credentials: creds,
        accessCapability: .manualDashboardSetupRequired(httpStatus: 403, apiCode: 9109)
    )
}

@MainActor
func makeSignInController(
    runner: StubHostCloudflaredRunner,
    configStore: HostCloudflareConfigStore,
    peerStore: InMemoryPeerStore = InMemoryPeerStore(),
    provisioner: any CloudflaredSignInProvisioning,
    supervisor: CloudflaredSupervisor? = nil,
    jwk: [String: String]? = nil,
    openURL: @escaping @MainActor (URL) -> Void = { _ in }
) throws -> HostSessionController {
    let jwksData: Data = if let jwk {
        try JSONSerialization.data(withJSONObject: ["keys": [jwk]])
    } else {
        Data(#"{"keys":[]}"#.utf8)
    }
    let resolvedSupervisor = supervisor ?? makeStubCloudflaredSupervisor(runner: runner, clock: { 1_800_000_000 })
    return try HostSessionController(
        hostStaticKey: NoisePrivateKey(),
        hostName: "Studio Mac",
        enableBonjour: false,
        peerStore: peerStore,
        captureSource: StubDisplayCaptureSource(
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)]
        ),
        encoderFactory: instantEncoder,
        inputInjector: StubHIDInjector(),
        accessibilityChecker: StubAccessibilityChecker(trusted: true),
        screenRecordingChecker: StubScreenRecordingChecker(granted: true),
        displayBoundsResolver: { _ in .defaultBounds },
        lanAddressResolver: { "192.168.1.40" },
        tailnetSettings: makeIsolatedHostTailnetSettings(),
        cloudflaredSupervisor: resolvedSupervisor,
        cloudflareConfigStore: configStore,
        cloudflaredSignInProvisioner: provisioner,
        cloudflareJWKSFetcher: StaticHostJWKSFetcher(data: jwksData),
        clock: { 1_800_000_000 },
        openURL: openURL
    )
}

final class RecordingCFKeychainBackend: KeychainRecordBackend, @unchecked Sendable {
    private let values = Mutex<[String: Data]>([:])
    private let failOnWrite = Mutex<Bool>(false)
    private let deletesBeforeFailure = Mutex<Int?>(nil)

    var allStoredStrings: [String] {
        values.withLock { dict in
            dict.values.compactMap { String(data: $0, encoding: .utf8) }
        }
    }

    func setFailOnWrite(_ fail: Bool) {
        failOnWrite.withLock { $0 = fail }
    }

    func setFailOnDelete(_ fail: Bool, after deletes: Int = 0) {
        deletesBeforeFailure.withLock { $0 = fail ? deletes : nil }
    }

    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        values.withLock { $0["\(service):\(account)"] }
    }

    func writeData(
        _ data: Data,
        service: String,
        account: String,
        accessibleAfterFirstUnlock _: Bool
    ) throws(NetworkAdapterError) {
        if failOnWrite.withLock({ $0 }) {
            throw .peerPersistenceFailed("keychain write rejected")
        }
        values.withLock { $0["\(service):\(account)"] = data }
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        let isRefused = deletesBeforeFailure.withLock { left in
            defer { left = left.map { max(0, $0 - 1) } }
            return left == 0
        }
        if isRefused {
            throw .peerPersistenceFailed("keychain delete rejected")
        }
        values.withLock { _ = $0.removeValue(forKey: "\(service):\(account)") }
    }
}

final class StubCloudflaredSignInProvisioner: CloudflaredSignInProvisioning, @unchecked Sendable {
    let signInURL: URL?
    let result: Result<CloudflareProvisionedTunnel, CloudflareSignInFailure>
    private let calls = Mutex<Int>(0)

    init(signInURL: URL?, result: Result<CloudflareProvisionedTunnel, CloudflareSignInFailure>) {
        self.signInURL = signInURL
        self.result = result
    }

    var callCount: Int {
        calls.withLock { $0 }
    }

    func signInAndProvision(
        preferredSubdomain _: CloudflareTunnelName,
        onSignInURL: @escaping @Sendable (URL) async -> Void,
        onPhaseChange: @escaping @Sendable (CloudflareSignInState) async -> Void
    ) async throws(CloudflareSignInFailure) -> CloudflareProvisionedTunnel {
        calls.withLock { $0 += 1 }
        if let signInURL {
            await onSignInURL(signInURL)
            await onPhaseChange(.awaitingBrowserSignIn(signInURL: signInURL))
        }
        await onPhaseChange(.provisioningTunnel)
        return try result.get()
    }
}

struct BlockingCloudflaredSignInProvisioner: CloudflaredSignInProvisioning {
    let gate: HostTestPauseGate

    func signInAndProvision(
        preferredSubdomain _: CloudflareTunnelName,
        onSignInURL _: @escaping @Sendable (URL) async -> Void,
        onPhaseChange: @escaping @Sendable (CloudflareSignInState) async -> Void
    ) async throws(CloudflareSignInFailure) -> CloudflareProvisionedTunnel {
        await onPhaseChange(.awaitingBrowserSignIn(signInURL: nil))
        await gate.pauseOnce()
        throw .signInCancelled
    }
}

struct GatedProvisionedSignInProvisioner: CloudflaredSignInProvisioning {
    let gate: HostTestPauseGate
    let result: CloudflareProvisionedTunnel

    func signInAndProvision(
        preferredSubdomain _: CloudflareTunnelName,
        onSignInURL _: @escaping @Sendable (URL) async -> Void,
        onPhaseChange: @escaping @Sendable (CloudflareSignInState) async -> Void
    ) async throws(CloudflareSignInFailure) -> CloudflareProvisionedTunnel {
        await onPhaseChange(.awaitingBrowserSignIn(signInURL: nil))
        await gate.pauseOnce()
        await onPhaseChange(.provisioningTunnel)
        return result
    }
}

struct GatedBinaryProvider: CloudflaredBinaryProviding {
    let gate: HostTestPauseGate

    func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
        await gate.pauseOnce()
        return URL(fileURLWithPath: "/usr/bin/true")
    }
}

final class FirstCallGatedBinaryProvider: CloudflaredBinaryProviding, @unchecked Sendable {
    private let gate: HostTestPauseGate
    private let calls = Mutex<Int>(0)

    init(gate: HostTestPauseGate) {
        self.gate = gate
    }

    func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
        let count = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if count == 1 {
            await gate.pauseOnce()
        }
        return URL(fileURLWithPath: "/usr/bin/true")
    }
}

struct FailingGatedBinaryProvider: CloudflaredBinaryProviding {
    let gate: HostTestPauseGate

    func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
        await gate.pauseOnce()
        throw .cloudflaredUnavailable("simulated launch failure")
    }
}

final class TwoAttemptSignInProvisioner: CloudflaredSignInProvisioning, @unchecked Sendable {
    private let firstResult: CloudflareProvisionedTunnel
    private let secondURL: URL
    private let secondGate: HostTestPauseGate
    private let calls = Mutex<Int>(0)

    init(firstResult: CloudflareProvisionedTunnel, secondURL: URL, secondGate: HostTestPauseGate) {
        self.firstResult = firstResult
        self.secondURL = secondURL
        self.secondGate = secondGate
    }

    func signInAndProvision(
        preferredSubdomain _: CloudflareTunnelName,
        onSignInURL: @escaping @Sendable (URL) async -> Void,
        onPhaseChange: @escaping @Sendable (CloudflareSignInState) async -> Void
    ) async throws(CloudflareSignInFailure) -> CloudflareProvisionedTunnel {
        let attempt = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if attempt == 1 {
            await onPhaseChange(.provisioningTunnel)
            return firstResult
        }
        await onSignInURL(secondURL)
        await onPhaseChange(.awaitingBrowserSignIn(signInURL: secondURL))
        await secondGate.pauseOnce()
        throw .signInCancelled
    }
}

final class BlockingCloseWireChannel: HostSessionWireChannel, @unchecked Sendable {
    let gate: HostTestPauseGate

    init(gate: HostTestPauseGate) {
        self.gate = gate
    }

    func sendHandshakeBytes(_: Data) async throws(NetworkAdapterError) {}

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        Data()
    }

    func sendEncryptedFrame(
        _: Data,
        performAuthorizedSubmit _: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        true
    }

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        Data()
    }

    func setDisconnectHandler(_: (@Sendable () -> Void)?) async {}

    func close() async {
        await gate.pauseOnce()
    }

    func closeGracefully() async {
        await close()
    }
}
