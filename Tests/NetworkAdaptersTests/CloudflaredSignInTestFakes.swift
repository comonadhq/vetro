import CryptoKit
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

#if os(macOS)
    func makeTempStagingRoot(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(prefix)-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func writeStagedCertPEM(_ pem: String, for launch: CloudflaredProcessLaunch) throws {
        let home = try #require(launch.environment["HOME"])
        let certDir = URL(fileURLWithPath: home).appendingPathComponent(".cloudflared", isDirectory: true)
        try FileManager.default.createDirectory(at: certDir, withIntermediateDirectories: true)
        try Data(pem.utf8).write(to: certDir.appendingPathComponent("cert.pem"))
    }

    func writeStagedCredJSON(
        accountTag: String,
        secret: String,
        tunnelID: String,
        for launch: CloudflaredProcessLaunch
    ) throws {
        let credIndex = try #require(launch.arguments.firstIndex(of: "--cred-file"))
        let credPath = launch.arguments[credIndex + 1]
        let credJSON = #"{"AccountTag":"\#(accountTag)","TunnelSecret":"\#(secret)","TunnelID":"\#(tunnelID)"}"#
        try Data(credJSON.utf8).write(to: URL(fileURLWithPath: credPath))
    }

    func makeTestProvisioner(
        runner: any CloudflaredProvisioningProcessRunning,
        apiClient: any CloudflareProvisioningAPIClient,
        stagingRoot: URL
    ) -> CloudflaredSignInProvisioner {
        CloudflaredSignInProvisioner(
            binaryProvider: StaticProvisioningBinaryProvider(),
            processRunner: runner,
            apiClient: apiClient,
            stagingParentDirectory: stagingRoot
        )
    }

    func makeFakeOriginCertPEM(zoneID: String, accountID: String, apiToken: String) -> String {
        let json = #"{"zoneID":"\#(zoneID)","accountID":"\#(accountID)","apiToken":"\#(apiToken)"}"#
        return """
        -----BEGIN ARGO TUNNEL TOKEN-----
        \(Data(json.utf8).base64EncodedString())
        -----END ARGO TUNNEL TOKEN-----
        """
    }

    final class BlockingLoginHandle: CloudflaredProvisioningProcessHandle {
        let outputLines: AsyncStream<String>
        private let lineContinuation: AsyncStream<String>.Continuation
        private let terminated = Mutex<Bool>(false)
        private let launched = Mutex<Bool>(false)
        private let launchWaiter = Mutex<CheckedContinuation<Void, Never>?>(nil)
        private let exitWaiter = Mutex<CheckedContinuation<Int32, Never>?>(nil)

        init() {
            let (stream, cont) = AsyncStream<String>.makeStream()
            outputLines = stream
            lineContinuation = cont
        }

        var wasTerminated: Bool {
            terminated.withLock { $0 }
        }

        func markLaunched() {
            let waiter = launchWaiter.withLock { current -> CheckedContinuation<Void, Never>? in
                launched.withLock { $0 = true }
                let captured = current
                current = nil
                return captured
            }
            waiter?.resume()
        }

        func waitUntilLaunched() async {
            await withCheckedContinuation { cont in
                if launched.withLock({ $0 }) {
                    cont.resume()
                } else {
                    launchWaiter.withLock { $0 = cont }
                }
            }
        }

        func terminate() async {
            terminated.withLock { $0 = true }
            lineContinuation.finish()
            let waiter = exitWaiter.withLock { current -> CheckedContinuation<Int32, Never>? in
                let captured = current
                current = nil
                return captured
            }
            waiter?.resume(returning: 15)
        }

        func waitUntilExit() async -> Int32 {
            await withCheckedContinuation { cont in
                if terminated.withLock({ $0 }) {
                    cont.resume(returning: 15)
                } else {
                    exitWaiter.withLock { $0 = cont }
                }
            }
        }
    }

    final class BlockingLoginRunner: CloudflaredProvisioningProcessRunning {
        let handle: BlockingLoginHandle

        init(handle: BlockingLoginHandle) {
            self.handle = handle
        }

        func launch(
            _: CloudflaredProcessLaunch
        ) throws(NetworkAdapterError) -> any CloudflaredProvisioningProcessHandle {
            handle.markLaunched()
            return handle
        }
    }

    struct StaticProvisioningBinaryProvider: CloudflaredBinaryProviding {
        func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
            URL(fileURLWithPath: "/usr/bin/true")
        }
    }

    final class FakeCloudflareAPIClient: CloudflareProvisioningAPIClient {
        let zoneNameResult: Result<String, NetworkAdapterError>
        let accessProbeResult: CloudflareAccessAppCheckResult
        private let tokens = Mutex<[String]>([])

        init(
            zoneNameResult: Result<String, NetworkAdapterError>,
            accessProbeResult: CloudflareAccessAppCheckResult
        ) {
            self.zoneNameResult = zoneNameResult
            self.accessProbeResult = accessProbeResult
        }

        var recordedTokens: [String] {
            tokens.withLock { $0 }
        }

        func resolveZoneName(zoneID _: String, apiToken: String) async throws(NetworkAdapterError) -> String {
            tokens.withLock { $0.append(apiToken) }
            return try zoneNameResult.get()
        }

        func probeAccessAppPermission(
            accountID _: String,
            apiToken: String
        ) async -> CloudflareAccessAppCheckResult {
            tokens.withLock { $0.append(apiToken) }
            return accessProbeResult
        }
    }

    final class ScriptedProvisioningHandle: CloudflaredProvisioningProcessHandle {
        let outputLines: AsyncStream<String>
        private let exitCode: Int32

        init(lines: [String], exitCode: Int32) {
            self.exitCode = exitCode
            outputLines = AsyncStream { continuation in
                for line in lines {
                    continuation.yield(line)
                }
                continuation.finish()
            }
        }

        func terminate() async {}

        func waitUntilExit() async -> Int32 {
            exitCode
        }
    }

    final class ScriptedProvisioningRunner: CloudflaredProvisioningProcessRunning {
        typealias StepHandler = @Sendable (CloudflaredProcessLaunch) throws -> (lines: [String], exitCode: Int32)
        private let onLogin: StepHandler
        private let onCreate: StepHandler
        private let onRouteDNS: StepHandler

        init(
            onLogin: @escaping StepHandler,
            onCreate: @escaping StepHandler,
            onRouteDNS: @escaping StepHandler
        ) {
            self.onLogin = onLogin
            self.onCreate = onCreate
            self.onRouteDNS = onRouteDNS
        }

        func launch(
            _ request: CloudflaredProcessLaunch
        ) throws(NetworkAdapterError) -> any CloudflaredProvisioningProcessHandle {
            let outcome: (lines: [String], exitCode: Int32)
            do {
                if request.arguments.contains("login") {
                    outcome = try onLogin(request)
                } else if request.arguments.contains("create") {
                    outcome = try onCreate(request)
                } else if request.arguments.contains("route") {
                    outcome = try onRouteDNS(request)
                } else {
                    throw NetworkAdapterError
                        .cloudflaredUnavailable("unexpected cloudflared command \(request.arguments)")
                }
            } catch let adapterError as NetworkAdapterError {
                throw adapterError
            } catch {
                throw .cloudflaredUnavailable("\(error)")
            }
            return ScriptedProvisioningHandle(lines: outcome.lines, exitCode: outcome.exitCode)
        }
    }

    final class ProvisioningRecordingSupervisorHandle: CloudflaredProcessHandle {
        let stderrLines: AsyncStream<String> = AsyncStream { $0.finish() }
        private let exited = Mutex<Bool>(false)
        private let waiter = Mutex<CheckedContinuation<Int32, Never>?>(nil)

        func terminate() async {
            let pending = waiter.withLock { current -> CheckedContinuation<Int32, Never>? in
                exited.withLock { $0 = true }
                let captured = current
                current = nil
                return captured
            }
            pending?.resume(returning: 0)
        }

        func waitUntilExit() async -> Int32 {
            await withCheckedContinuation { continuation in
                if exited.withLock({ $0 }) {
                    continuation.resume(returning: 0)
                } else {
                    waiter.withLock { $0 = continuation }
                }
            }
        }
    }

    final class ProvisioningRecordingSupervisorRunner: CloudflaredProcessRunning {
        private let launches = Mutex<[CloudflaredProcessLaunch]>([])

        var recordedLaunches: [CloudflaredProcessLaunch] {
            launches.withLock { $0 }
        }

        func launch(_ request: CloudflaredProcessLaunch) throws(NetworkAdapterError) -> any CloudflaredProcessHandle {
            launches.withLock { $0.append(request) }
            return ProvisioningRecordingSupervisorHandle()
        }
    }

    struct StaticProvisionerJWKSFetcher: CloudflareJWKSFetcher {
        let data: Data
        func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
            data
        }
    }

    struct ProvisionerJWKFixture {
        let jwk: [String: String]
        let signJWT: ([String: Any]) throws -> String

        func signOwnerJWT(email: String) throws -> String {
            try signJWT([
                "iss": "https://comonad.cloudflareaccess.com",
                "aud": ["vetro-aud"],
                "exp": 1_800_000_900,
                "email": email
            ])
        }

        func makeAccessValidator() throws -> CloudflareAccessJWKSValidator {
            let jwksData = try JSONSerialization.data(withJSONObject: ["keys": [jwk]])
            let policy = CloudflareAccessPolicy(
                teamDomain: "comonad.cloudflareaccess.com",
                requiredAudience: "vetro-aud",
                allowedEmails: ["owner@comonad.co.uk"]
            )
            return try CloudflareAccessJWKSValidator(
                policy: policy,
                fetcher: StaticProvisionerJWKSFetcher(data: jwksData),
                clock: { 1_800_000_000 }
            )
        }
    }

    func makeProvisionerTestES256Fixture(kid: String) throws -> ProvisionerJWKFixture {
        let privateKey = P256.Signing.PrivateKey()
        let rawPub = privateKey.publicKey.rawRepresentation
        let jwk: [String: String] = [
            "kid": kid,
            "kty": "EC",
            "crv": "P-256",
            "alg": "ES256",
            "x": NoiseEncoding.encodeBase64URL(Data(rawPub.prefix(32))),
            "y": NoiseEncoding.encodeBase64URL(Data(rawPub.suffix(32)))
        ]
        return ProvisionerJWKFixture(jwk: jwk) { claims in
            let headerData = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid, "typ": "JWT"])
            let payloadData = try JSONSerialization.data(withJSONObject: claims)
            let headerEncoded = NoiseEncoding.encodeBase64URL(headerData)
            let payloadEncoded = NoiseEncoding.encodeBase64URL(payloadData)
            let signingInput = "\(headerEncoded).\(payloadEncoded)"
            let sig = try privateKey.signature(for: Data(signingInput.utf8)).rawRepresentation
            return "\(signingInput).\(NoiseEncoding.encodeBase64URL(sig))"
        }
    }

    struct PairedNamedTunnelTestServer {
        let server: HostDualWebSocketServer
        let port: UInt16
        let hostKey: NoisePrivateKey
        let clientKey: NoisePrivateKey
    }

    func makePairedNamedTunnelTestServer() async throws -> PairedNamedTunnelTestServer {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "p1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1_800_000_000)
        )
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: nil),
            clock: { 1_800_000_000 }
        )
        let port = try await server.listen(port: 0)
        return PairedNamedTunnelTestServer(server: server, port: port, hostKey: hostKey, clientKey: clientKey)
    }

    final class WebSocketOpenWaitDelegate: NSObject, URLSessionWebSocketDelegate, Sendable {
        private let stream: AsyncStream<Result<Void, any Error>>
        private let continuation: AsyncStream<Result<Void, any Error>>.Continuation

        override init() {
            let (stream, continuation) = AsyncStream<Result<Void, any Error>>.makeStream()
            self.stream = stream
            self.continuation = continuation
            super.init()
        }

        func waitUntilOpened() async throws {
            for await result in stream {
                try result.get()
                return
            }
            throw NetworkAdapterError.connectionClosed
        }

        func urlSession(
            _: URLSession,
            webSocketTask _: URLSessionWebSocketTask,
            didOpenWithProtocol _: String?
        ) {
            continuation.yield(.success(()))
            continuation.finish()
        }

        func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
            if let error {
                continuation.yield(.failure(error))
            }
            continuation.finish()
        }
    }
#endif
