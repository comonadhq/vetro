import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

#if os(macOS)
    import Darwin

    private let signedCloudflaredFixture = URL(filePath: "/usr/bin/true")
    private let otherSignedFile = URL(filePath: "/usr/bin/false")

    @Suite("Host cloudflared binary integrity")
    struct CloudflaredBinaryIntegrityTests {
        @Test("A retained archive marker cannot authorize a different signed binary [control:cf-binary-digest]")
        func changedCache() async throws {
            let fixture = try BinaryFixture()
            defer { fixture.remove() }
            let provider = try fixture.provider()
            #expect(try await provider.resolveBinaryURL() == fixture.binary)

            try fixture.replace(with: Data(contentsOf: otherSignedFile))
            await #expect(throws: NetworkAdapterError.cloudflaredUnavailable("cloudflared binary checksum mismatch")) {
                _ = try await provider.resolveBinaryURL()
            }
            #expect(try String(contentsOf: fixture.marker, encoding: .utf8) == fixture.archiveDigest)
        }

        @Test("A valid legacy cache becomes private before use [control:cf-binary-private]")
        func privateCache() async throws {
            let fixture = try BinaryFixture()
            defer { fixture.remove() }
            let paths = [fixture.root, fixture.directory, fixture.binary]
            for path in paths {
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
            }
            #expect(try await fixture.provider().resolveBinaryURL() == fixture.binary)
            for path in paths {
                var info = stat()
                try #require(lstat(path.path, &info) == 0)
                #expect(info.st_mode & 0o7777 == 0o700)
            }
        }

        enum Link: CaseIterable {
            case root, version, binary, bundled
        }

        @Test("A link cannot supply a directory or binary [control:cf-binary-links]", arguments: Link.allCases)
        func refusesLinks(_ link: Link) async throws {
            let fixture = try BinaryFixture()
            let destination = fixture.root.deletingLastPathComponent().appending(path: UUID().uuidString)
            defer {
                fixture.remove()
                try? FileManager.default.removeItem(at: destination)
            }
            let path = switch link {
            case .root: fixture.root
            case .version: fixture.directory
            case .binary, .bundled: fixture.binary
            }
            let fm = FileManager.default
            if link == .bundled {
                try fixture.makeBundlePrivate()
            }
            try fm.moveItem(at: path, to: destination)
            try fm.createSymbolicLink(at: path, withDestinationURL: destination)
            let provider = try fixture.provider(bundle: link == .bundled ? fixture.binary : nil)
            await #expect(throws: NetworkAdapterError.cloudflaredUnavailable("unsafe cloudflared path")) {
                _ = try await provider.resolveBinaryURL()
            }
        }

        @Test("The bundle needs the pinned executable on every read [control:cf-binary-bundle]")
        func changedBundle() async throws {
            let fixture = try BinaryFixture()
            defer { fixture.remove() }
            let provider = try fixture.provider(bundle: fixture.binary)
            await #expect(throws: NetworkAdapterError.cloudflaredUnavailable("unsafe cloudflared path")) {
                _ = try await provider.resolveBinaryURL()
            }
            try fixture.makeBundlePrivate()
            #expect(try await provider.resolveBinaryURL() == fixture.binary)
            try fixture.replace(with: Data(contentsOf: otherSignedFile))
            try fixture.makeBundlePrivate()
            await #expect(throws: NetworkAdapterError.cloudflaredUnavailable("cloudflared binary checksum mismatch")) {
                _ = try await provider.resolveBinaryURL()
            }
        }

        @Test("A matching digest cannot authorize an unsigned file [control:cf-binary-signature]")
        func unsignedFile() async throws {
            let fixture = try BinaryFixture()
            defer { fixture.remove() }
            let unsigned = Data("unsigned fixture".utf8)
            try fixture.replace(with: unsigned)
            let provider = try fixture.provider(expected: unsigned)
            await #expect(throws: NetworkAdapterError.cloudflaredUnavailable("invalid cloudflared signature")) {
                _ = try await provider.resolveBinaryURL()
            }
        }

        @Test(
            "Provisioning rechecks the binary between commands [control:cf-binary-per-launch]",
            arguments: [["login"], ["login", "create"], ["login", "create", "route"]]
        )
        func invalidatedDuringSignIn(_ expected: [String]) async throws {
            let fixture = try BinaryFixture()
            defer { fixture.remove() }
            let launches = Mutex<[String]>([])
            @Sendable func record(_ command: String) throws {
                let seen = launches.withLock { list in
                    list.append(command)
                    return list
                }
                if seen == expected {
                    try fixture.replace(with: Data(contentsOf: otherSignedFile))
                }
            }
            let runner = ScriptedProvisioningRunner(
                onLogin: { launch in
                    try record("login")
                    let pem = makeFakeOriginCertPEM(zoneID: "zone", accountID: "account", apiToken: "test")
                    try writeStagedCertPEM(pem, for: launch)
                    return ([], 0)
                },
                onCreate: { launch in
                    try record("create")
                    try writeStagedCredJSON(
                        accountTag: "account",
                        secret: Data(repeating: 1, count: 32).base64EncodedString(),
                        tunnelID: "11111111-2222-3333-4444-555555555555",
                        for: launch
                    )
                    return ([], 0)
                },
                onRouteDNS: { _ in
                    try record("route")
                    return ([], 1)
                }
            )
            let provisioner = try CloudflaredSignInProvisioner(
                binaryProvider: fixture.provider(),
                processRunner: runner,
                apiClient: FakeCloudflareAPIClient(
                    zoneNameResult: .success("example.com"),
                    accessProbeResult: .manualDashboardSetupRequired(httpStatus: 403, apiCode: nil)
                ),
                stagingParentDirectory: fixture.root
            )
            await #expect(throws: CloudflareSignInFailure.cloudflaredUnavailable) {
                _ = try await provisioner.signInAndProvision(
                    preferredSubdomain: .vetroTunnel(deviceName: "Studio Mac"),
                    onSignInURL: { _ in },
                    onPhaseChange: { _ in }
                )
            }
            #expect(launches.withLock { $0 } == expected)
            let contents = try FileManager.default.contentsOfDirectory(atPath: fixture.root.path)
            #expect(contents == [fixture.directory.lastPathComponent])
        }
    }

    private struct BinaryFixture {
        let root: URL
        let directory: URL
        let binary: URL
        let marker: URL
        let archiveDigest = String(repeating: "a", count: 64)
        let signedBytes: Data

        init() throws {
            root = try makeTempStagingRoot(prefix: "vetro-binary")
            directory = root.appending(path: "test-1", directoryHint: .isDirectory)
            binary = directory.appending(path: "cloudflared")
            marker = directory.appending(path: "archive.sha256")
            signedBytes = try Data(contentsOf: signedCloudflaredFixture)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try archiveDigest.write(to: marker, atomically: true, encoding: .utf8)
            try replace(with: signedBytes)
        }

        func replace(with data: Data) throws {
            try data.write(to: binary, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        }

        func makeBundlePrivate() throws {
            for url in [directory, binary] {
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            }
        }

        func provider(bundle: URL? = nil, expected: Data? = nil) throws -> DefaultCloudflaredBinaryProvider {
            try DefaultCloudflaredBinaryProvider(
                artifact: CloudflaredBinaryArtifact(
                    version: directory.lastPathComponent,
                    archiveURL: #require(URL(string: "https://example.com/cloudflared.tgz")),
                    archiveSHA256Hex: archiveDigest,
                    binarySHA256Hex: DefaultCloudflaredBinaryProvider.sha256Hex(expected ?? signedBytes)
                ),
                bundledURL: bundle,
                cacheDirectory: root,
                downloader: OfflineDownloader()
            )
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private struct OfflineDownloader: CloudflaredArchiveDownloader {
        func downloadArchive(from _: URL) async throws(NetworkAdapterError) -> Data {
            Issue.record("A local candidate must not cause a download")
            throw .cloudflaredUnavailable("unexpected download")
        }
    }

    final class CloudflaredTestArchive: CloudflaredArchiveDownloader {
        let digest: String
        let binaryDigest: String
        private let bytes: Data
        let requests = Mutex<[URL]>([])

        private init(bytes: Data, digest: String, binaryDigest: String) {
            self.bytes = bytes
            self.digest = digest
            self.binaryDigest = binaryDigest
        }

        static func create(in root: URL) async throws -> CloudflaredTestArchive {
            let source = root.appending(path: "src", directoryHint: .isDirectory)
            let archive = root.appending(path: "cloudflared.tgz")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            let data = try Data(contentsOf: signedCloudflaredFixture)
            let binaryDigest = DefaultCloudflaredBinaryProvider.sha256Hex(data)
            try data.write(to: source.appending(path: "cloudflared"))
            let tar = Process()
            tar.executableURL = URL(filePath: "/usr/bin/tar")
            tar.arguments = ["-czf", archive.path, "-C", source.path, "cloudflared"]
            let status = try await runProcessAndWaitForExit(tar)
            try #require(status == 0)
            let bytes = try Data(contentsOf: archive)
            let digest = DefaultCloudflaredBinaryProvider.sha256Hex(bytes)
            return CloudflaredTestArchive(bytes: bytes, digest: digest, binaryDigest: binaryDigest)
        }

        func freshCopy() -> CloudflaredTestArchive {
            CloudflaredTestArchive(bytes: bytes, digest: digest, binaryDigest: binaryDigest)
        }

        func downloadArchive(from url: URL) async throws(NetworkAdapterError) -> Data {
            requests.withLock { $0.append(url) }
            return bytes
        }

        func provider(
            cache: URL,
            archivePin: String? = nil,
            binaryPin: String? = nil
        ) throws -> DefaultCloudflaredBinaryProvider {
            try DefaultCloudflaredBinaryProvider(
                artifact: CloudflaredBinaryArtifact(
                    version: "test-1",
                    archiveURL: #require(URL(string: "https://example.com/cloudflared.tgz")),
                    archiveSHA256Hex: archivePin ?? digest,
                    binarySHA256Hex: binaryPin ?? binaryDigest
                ),
                bundledURL: nil,
                cacheDirectory: cache,
                downloader: self
            )
        }
    }

    extension CloudflaredBinaryIntegrityTests {
        private typealias Resolution = (URL) async throws(NetworkAdapterError) -> URL
        private enum Order: CaseIterable {
            case left, right, leftIdentity, rightIdentity
        }

        private func then(_ first: @escaping Resolution, _ second: @escaping Resolution) -> Resolution {
            { url async throws(NetworkAdapterError) in
                try await second(first(url))
            }
        }

        @Test(
            "Only a verified install can supply later reads [control:cf-binary-install]",
            arguments: [false, true]
        )
        func installAndRead(rejectBinary: Bool) async throws {
            let root = try makeTempStagingRoot(prefix: "vetro-install")
            defer { try? FileManager.default.removeItem(at: root) }
            let templateArchive = try await CloudflaredTestArchive.create(in: root)
            for order in Order.allCases {
                let archive = templateArchive.freshCopy()
                let cache = root.appending(path: UUID().uuidString)
                let provider = try archive.provider(cache: cache, binaryPin: rejectBinary ? archive.digest : nil)
                let directory = cache.appending(path: provider.artifact.version)
                let path = directory.appending(path: "cloudflared")
                let reads = Mutex<[URL]>([])
                let resolve: Resolution = { previous async throws(NetworkAdapterError) in
                    reads.withLock { $0.append(previous) }
                    return try await provider.resolveBinaryURL()
                }
                let identity: Resolution = { $0 }
                let left = then(then(resolve, resolve), resolve)
                let run = switch order {
                case .left: left
                case .right: then(resolve, then(resolve, resolve))
                case .leftIdentity: then(identity, left)
                case .rightIdentity: then(left, identity)
                }
                if rejectBinary {
                    let error = NetworkAdapterError.cloudflaredUnavailable("cloudflared binary checksum mismatch")
                    await #expect(throws: error) { _ = try await run(cache) }
                    #expect(reads.withLock { $0 } == [cache])
                    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
                } else {
                    #expect(try await run(cache) == path)
                    #expect(reads.withLock { $0 } == [cache, path, path])
                    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["cloudflared"])
                }
                #expect(archive.requests.withLock { $0 } == [provider.artifact.archiveURL])
            }
        }

        enum MonadLawCase: CaseIterable {
            case success, badBinaryDigest, quickDisabled
        }

        private enum MonadGrouping: CaseIterable {
            case leftAssoc, rightAssoc, leftIdentity, rightIdentity
        }

        private struct MonadOutcome: Equatable {
            let result: Result<CloudflaredTunnelState, NetworkAdapterError>
            let effects: [String]
        }

        private func kleisli<A, B, C>(
            _ first: @escaping (A) async throws(NetworkAdapterError) -> B,
            _ second: @escaping (B) async throws(NetworkAdapterError) -> C
        ) -> (A) async throws(NetworkAdapterError) -> C {
            { value async throws(NetworkAdapterError) in
                try await second(first(value))
            }
        }

        @Test(
            "Quick Tunnel lifecycle satisfies monad identity and associativity laws [control:cf-quick-monad-laws]",
            arguments: MonadLawCase.allCases
        )
        func quickTunnelLifecycleMonadLaws(_ scenario: MonadLawCase) async throws {
            let root = try makeTempStagingRoot(prefix: "vetro-monad")
            defer { try? FileManager.default.removeItem(at: root) }
            let templateArchive = try await CloudflaredTestArchive.create(in: root)
            var outcomes: [MonadOutcome] = []
            for grouping in MonadGrouping.allCases {
                let outcome = try await runQuickTunnelMonadCase(
                    scenario,
                    grouping: grouping,
                    root: root,
                    templateArchive: templateArchive
                )
                outcomes.append(outcome)
            }
            let expected = switch scenario {
            case .success:
                MonadOutcome(result: .success(.stopped), effects: ["download", "launch", "terminate"])
            case .badBinaryDigest:
                MonadOutcome(
                    result: .failure(.cloudflaredUnavailable("cloudflared binary checksum mismatch")),
                    effects: ["download"]
                )
            case .quickDisabled:
                MonadOutcome(result: .failure(.quickTunnelDisabled), effects: ["download"])
            }
            #expect(outcomes == Array(repeating: expected, count: MonadGrouping.allCases.count))
        }

        private func runQuickTunnelMonadCase(
            _ scenario: MonadLawCase,
            grouping: MonadGrouping,
            root: URL,
            templateArchive: CloudflaredTestArchive
        ) async throws -> MonadOutcome {
            let log = EffectLog()
            let cache = root.appending(path: UUID().uuidString)
            let baseArchive = templateArchive.freshCopy()
            let binaryPin = scenario == .badBinaryDigest ? baseArchive.digest : baseArchive.binaryDigest
            let provider = try DefaultCloudflaredBinaryProvider(
                artifact: CloudflaredBinaryArtifact(
                    version: "test-1",
                    archiveURL: #require(URL(string: "https://example.com/cloudflared.tgz")),
                    archiveSHA256Hex: baseArchive.digest,
                    binarySHA256Hex: binaryPin
                ),
                bundledURL: nil,
                cacheDirectory: cache,
                downloader: EffectRecordingDownloader(base: baseArchive, log: log)
            )
            let supervisor = CloudflaredSupervisor(
                binaryProvider: provider,
                processRunner: EffectRecordingQuickRunner(log: log),
                clock: { 1_800_000_000 },
                quickTunnelStartupTimeoutSeconds: 5.0
            )
            let policy = QuickTunnelGuard(
                isEnabled: scenario != .quickDisabled,
                requiresHostApproval: true,
                maxIdleSeconds: 60
            )
            let resolve: (URL) async throws(NetworkAdapterError) -> URL = { _ in try await provider.resolveBinaryURL() }
            let startQuick: (URL) async throws(NetworkAdapterError) -> TransportRoute = { _ in
                try await supervisor.startQuickTunnel(
                    localPort: 8443, policyGuard: policy, startedAtUnixSeconds: 1_800_000_000, startEpoch: 1
                )
            }
            let stopTunnel: (TransportRoute) async throws(NetworkAdapterError) -> CloudflaredTunnelState = { _ in
                await supervisor.stop()
                return await supervisor.state
            }
            let pureURL: (URL) async throws(NetworkAdapterError) -> URL = { $0 }
            let pureState: (CloudflaredTunnelState) async throws(NetworkAdapterError) -> CloudflaredTunnelState = { $0 }
            let pipeline: (URL) async throws(NetworkAdapterError) -> CloudflaredTunnelState = switch grouping {
            case .leftAssoc: kleisli(kleisli(resolve, startQuick), stopTunnel)
            case .rightAssoc: kleisli(resolve, kleisli(startQuick, stopTunnel))
            case .leftIdentity: kleisli(pureURL, kleisli(resolve, kleisli(startQuick, stopTunnel)))
            case .rightIdentity: kleisli(kleisli(kleisli(resolve, startQuick), stopTunnel), pureState)
            }
            let result: Result<CloudflaredTunnelState, NetworkAdapterError>
            do throws(NetworkAdapterError) {
                let state = try await pipeline(cache)
                #expect(await supervisor.activeRoute == nil)
                result = .success(state)
            } catch {
                result = .failure(error)
            }
            return MonadOutcome(result: result, effects: log.snapshot)
        }
    }
#endif
