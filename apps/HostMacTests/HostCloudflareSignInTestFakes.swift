import Foundation
import NetworkAdapters
import Synchronization
import TransportCore
@testable import VetroHost

final class RecordingCFKeychainBackend: KeychainRecordBackend, @unchecked Sendable {
    private let values = Mutex<[String: Data]>([:])
    private let failOnWrite = Mutex<Bool>(false)
    private let failOnDelete = Mutex<Bool>(false)

    var allStoredStrings: [String] {
        values.withLock { dict in
            dict.values.compactMap { String(data: $0, encoding: .utf8) }
        }
    }

    func setFailOnWrite(_ fail: Bool) {
        failOnWrite.withLock { $0 = fail }
    }

    func setFailOnDelete(_ fail: Bool) {
        failOnDelete.withLock { $0 = fail }
    }

    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        values.withLock { $0["\(service):\(account)"] }
    }

    func writeData(_ data: Data, service: String, account: String) throws(NetworkAdapterError) {
        if failOnWrite.withLock({ $0 }) {
            throw .peerPersistenceFailed("keychain write rejected")
        }
        values.withLock { $0["\(service):\(account)"] = data }
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        if failOnDelete.withLock({ $0 }) {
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

struct GatedBinaryProvider: CloudflaredBinaryProviding {
    let gate: HostTestPauseGate

    func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
        await gate.pauseOnce()
        return URL(fileURLWithPath: "/usr/bin/true")
    }
}
