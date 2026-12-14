import CoreProtocol
import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import VetroHost

@MainActor
@Suite("Host Remote Update Dual Signature and Preflight Verification", .serialized)
struct HostRemoteUpdateSignatureTests {
    @Test("Dual signature verifier requires both Ed25519 and Developer ID checks")
    func dualSignatureVerifierRequiresBothEd25519AndDeveloperID() throws {
        let fixture = try makeStagedSignatureFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempRoot) }

        let bothPass = SystemHostUpdateSignatureVerifier(
            installationRootOverride: fixture.tempRoot,
            persistentDownloadsRootOverride: fixture.persistentRoot,
            codeSignatureChecker: { _, _, _ in true }
        )
        #expect(bothPass.verifyStagedUpdate(fixture.baseInput) == .verified)

        let wrongPubKey = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        #expect(bothPass.verifyStagedUpdate(HostUpdateStagedVerificationInput(
            expectedVersion: fixture.target,
            expectedEdPublicKeyBase64: wrongPubKey,
            expectedEdSignatureBase64: fixture.validSig,
            hostBundleURL: Bundle.main.bundleURL,
            hostBundleIdentifier: "uk.co.comonad.vetro.host",
            minimumModifiedAt: Date().addingTimeInterval(-10)
        )) == .rejectedEd25519)

        let devIDFail = SystemHostUpdateSignatureVerifier(
            installationRootOverride: fixture.tempRoot,
            codeSignatureChecker: { _, _, _ in false }
        )
        #expect(devIDFail.verifyStagedUpdate(fixture.baseInput) == .rejectedDeveloperID)
        #expect(
            SystemHostUpdateSignatureVerifier(installationRootOverride: fixture.tempRoot)
                .verifyStagedUpdate(fixture.baseInput) == .rejectedDeveloperID
        )

        try Data("tampered-vetro-archive-payload".utf8).write(to: fixture.archiveURL)
        #expect(bothPass.verifyStagedUpdate(fixture.baseInput) == .rejectedEd25519)
    }

    @Test("PersistentDownloads verifier uses Sparkle token/name/archive layout and purges tampered downloads")
    func persistentDownloadsVerifierPurgesTamperedDownloadsBeforeExtraction() throws {
        let fixture = try makeStagedSignatureFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempRoot) }

        let verifier = SystemHostUpdateSignatureVerifier(
            installationRootOverride: fixture.tempRoot,
            persistentDownloadsRootOverride: fixture.persistentRoot,
            codeSignatureChecker: { _, _, _ in true }
        )
        let oldTokenDir = fixture.persistentRoot.appendingPathComponent("OLDTOKEN1", isDirectory: true)
        let oldNameDir = oldTokenDir.appendingPathComponent("VetroHost 10001001", isDirectory: true)
        try FileManager.default.createDirectory(at: oldNameDir, withIntermediateDirectories: true)
        let oldArchive = oldNameDir.appendingPathComponent("VetroHost-1.0.1.zip")
        try Data("stale-old-archive".utf8).write(to: oldArchive)
        let preSnapshot = verifier.existingPersistentDownloadTokenNames(bundleIdentifier: "uk.co.comonad.vetro.host")
        #expect(preSnapshot == ["OLDTOKEN1"])

        let newNameDir = fixture.persistentTokenDir.appendingPathComponent("VetroHost 10001002", isDirectory: true)
        try FileManager.default.createDirectory(at: newNameDir, withIntermediateDirectories: true)
        let persistentArchive = newNameDir.appendingPathComponent("VetroHost-1.0.2.zip")
        try fixture.archiveBytes.write(to: persistentArchive)

        let dlInput = HostUpdateDownloadedArchiveCheckInput(
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedArchiveSHA256: fixture.archiveDigest,
            expectedEdPublicKeyBase64: fixture.validPubKey,
            expectedEdSignatureBase64: fixture.validSig,
            minimumModifiedAt: Date().addingTimeInterval(-10),
            preDownloadTokenNames: preSnapshot
        )
        #expect(verifier.verifyAndPurgeUnverifiedPersistentDownloads(dlInput) == true)
        #expect(FileManager.default.fileExists(atPath: persistentArchive.path))
        #expect(FileManager.default.fileExists(atPath: oldArchive.path))

        try Data("tampered-download-bytes".utf8).write(to: persistentArchive)
        #expect(verifier.verifyAndPurgeUnverifiedPersistentDownloads(dlInput) == false)
        #expect(!FileManager.default.fileExists(atPath: persistentArchive.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.persistentTokenDir.path))
        #expect(FileManager.default.fileExists(atPath: oldArchive.path))
    }

    @Test("PersistentDownloads verifier rejects shallow files, symlinks, and forcePurge downloads")
    func persistentDownloadsVerifierRejectsMalformedLayoutsAndForcePurge() throws {
        let fixture = try makeStagedSignatureFixture()
        defer { try? FileManager.default.removeItem(at: fixture.tempRoot) }

        let verifier = SystemHostUpdateSignatureVerifier(
            installationRootOverride: fixture.tempRoot,
            persistentDownloadsRootOverride: fixture.persistentRoot,
            codeSignatureChecker: { _, _, _ in true }
        )
        let preSnapshot = verifier.existingPersistentDownloadTokenNames(bundleIdentifier: "uk.co.comonad.vetro.host")
        let dlInput = HostUpdateDownloadedArchiveCheckInput(
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedArchiveSHA256: fixture.archiveDigest,
            expectedEdPublicKeyBase64: fixture.validPubKey,
            expectedEdSignatureBase64: fixture.validSig,
            minimumModifiedAt: Date().addingTimeInterval(-10),
            preDownloadTokenNames: preSnapshot
        )

        let shallowTokenDir = fixture.persistentRoot.appendingPathComponent("SHALLOW1", isDirectory: true)
        try FileManager.default.createDirectory(at: shallowTokenDir, withIntermediateDirectories: true)
        try fixture.archiveBytes.write(to: shallowTokenDir.appendingPathComponent("VetroHost-1.0.2.zip"))
        #expect(verifier.verifyAndPurgeUnverifiedPersistentDownloads(dlInput) == false)
        #expect(!FileManager.default.fileExists(atPath: shallowTokenDir.path))

        let symlinkTokenDir = fixture.persistentRoot.appendingPathComponent("SYMLINK1", isDirectory: true)
        let symlinkNameDir = symlinkTokenDir.appendingPathComponent("VetroHost 10001002", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkNameDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symlinkNameDir.appendingPathComponent("VetroHost-1.0.2.zip"),
            withDestinationURL: fixture.archiveURL
        )
        #expect(verifier.verifyAndPurgeUnverifiedPersistentDownloads(dlInput) == false)
        #expect(!FileManager.default.fileExists(atPath: symlinkTokenDir.path))

        let purgeTokenDir = fixture.persistentRoot.appendingPathComponent("PURGE1", isDirectory: true)
        let purgeNameDir = purgeTokenDir.appendingPathComponent("VetroHost 10001002", isDirectory: true)
        try FileManager.default.createDirectory(at: purgeNameDir, withIntermediateDirectories: true)
        try fixture.archiveBytes.write(to: purgeNameDir.appendingPathComponent("VetroHost-1.0.2.zip"))
        let forcePurgeInput = HostUpdateDownloadedArchiveCheckInput(
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedArchiveSHA256: fixture.archiveDigest,
            expectedEdPublicKeyBase64: fixture.validPubKey,
            expectedEdSignatureBase64: fixture.validSig,
            minimumModifiedAt: Date().addingTimeInterval(-10),
            preDownloadTokenNames: preSnapshot,
            forcePurge: true
        )
        #expect(verifier.verifyAndPurgeUnverifiedPersistentDownloads(forcePurgeInput) == false)
        #expect(!FileManager.default.fileExists(atPath: purgeTokenDir.path))
    }

    @Test("Preflight verifier extracts real zip and requires both Ed25519 and Developer ID checks")
    func preflightVerifierChecksRealZipEd25519AndDeveloperID() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-preflight-test-\(UUID().uuidString)", isDirectory: true)
        let zipURL = try buildUnsignedHostZip(in: tempRoot)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let zipBytes = try Data(contentsOf: zipURL)
        let signingKey = Curve25519.Signing.PrivateKey()
        let validSig = try signingKey.signature(for: zipBytes).base64EncodedString()
        let validPubKey = signingKey.publicKey.rawRepresentation.base64EncodedString()
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let httpsURL = try #require(URL(string: "https://vetro.comonad.co.uk/releases/VetroHost-1.0.2.zip"))
        let request = HostUpdatePreflightRequest(
            expectedVersion: target,
            fileURL: httpsURL,
            expectedEdPublicKeyBase64: validPubKey,
            expectedEdSignatureBase64: validSig,
            hostBundleURL: Bundle.main.bundleURL,
            hostBundleIdentifier: "uk.co.comonad.vetro.host"
        )
        let downloader: SystemHostUpdateArchivePreflightVerifier.ArchiveDownloader = { _, destination, onProgress in
            onProgress(50)
            return (try? FileManager.default.copyItem(at: zipURL, to: destination)) != nil
        }

        let passing = SystemHostUpdateArchivePreflightVerifier(
            archiveDownloader: downloader,
            codeSignatureChecker: { _, _, _ in true }
        )
        let outcome = await passing.downloadAndVerify(request, onProgress: { _, _ in })
        guard case let .verified(verifiedArchive) = outcome else {
            Issue.record("Expected verified preflight archive")
            return
        }
        defer { verifiedArchive.cleanupStagingDirectory() }
        #expect(verifiedArchive.archiveSHA256 == Data(SHA256.hash(data: zipBytes)))
        #expect(verifiedArchive.archiveFileURL != nil)

        let failedDevID = SystemHostUpdateArchivePreflightVerifier(archiveDownloader: downloader)
        #expect(await failedDevID.downloadAndVerify(request, onProgress: { _, _ in }) == .signatureInvalid)

        let badSigRequest = HostUpdatePreflightRequest(
            expectedVersion: target,
            fileURL: httpsURL,
            expectedEdPublicKeyBase64: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
                .base64EncodedString(),
            expectedEdSignatureBase64: validSig,
            hostBundleURL: Bundle.main.bundleURL,
            hostBundleIdentifier: "uk.co.comonad.vetro.host"
        )
        #expect(await passing.downloadAndVerify(badSigRequest, onProgress: { _, _ in }) == .signatureInvalid)
    }

    @Test("Preflight and staged verifiers reject archives with ambiguous Sparkle bundle selection")
    func verifiersRejectAmbiguousSparkleBundleSelection() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-s2-ambig-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let hostBundleURL = tempRoot.appendingPathComponent("VetroHost.app", isDirectory: true)
        try writeAppBundle(at: hostBundleURL, id: "uk.co.comonad.vetro.host", version: "1.0.0", build: "10000999")

        let shadowedZip = try buildAmbiguousZip(
            in: tempRoot.appendingPathComponent("case-shadow", isDirectory: true),
            entries: [
                BundleSpec(
                    relativePath: "OtherName.app",
                    id: "uk.co.comonad.vetro.host",
                    version: "1.0.2",
                    build: "10001002"
                ),
                BundleSpec(relativePath: "VetroHost.app", id: "com.evil.shadow", version: "9.9.9", build: "999")
            ]
        )
        #expect(
            try await runPreflight(zipURL: shadowedZip, hostBundleURL: hostBundleURL, target: target)
                == .signatureInvalid
        )

        let nestedZip = try buildAmbiguousZip(
            in: tempRoot.appendingPathComponent("case-nested", isDirectory: true),
            entries: [
                BundleSpec(
                    relativePath: "VetroHost.app",
                    id: "uk.co.comonad.vetro.host",
                    version: "1.0.2",
                    build: "10001002"
                ),
                BundleSpec(
                    relativePath: "nested/VetroHost.app",
                    id: "com.evil.nested",
                    version: "1.0.2",
                    build: "10001002"
                )
            ]
        )
        #expect(
            try await runPreflight(zipURL: nestedZip, hostBundleURL: hostBundleURL, target: target)
                == .signatureInvalid
        )
    }

    @Test("Staged verifier rejects extraction folders that also contain a package or extra app")
    func stagedVerifierRejectsAmbiguousExtractionDirectory() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-s2-stage-ambig-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let hostBundleURL = tempRoot.appendingPathComponent("VetroHost.app", isDirectory: true)
        try writeAppBundle(at: hostBundleURL, id: "uk.co.comonad.vetro.host", version: "1.0.0", build: "10000999")

        let pkgStage = tempRoot.appendingPathComponent("stage-pkg/STAGE1", isDirectory: true)
        let pkgExtract = pkgStage.appendingPathComponent("EXTR1", isDirectory: true)
        try writeAppBundle(
            at: pkgExtract.appendingPathComponent("VetroHost.app", isDirectory: true),
            id: "uk.co.comonad.vetro.host",
            version: "1.0.2",
            build: "10001002"
        )
        try Data("pkg-bytes".utf8).write(to: pkgExtract.appendingPathComponent("VetroHost.pkg"))
        let archiveBytes = Data("signed-archive".utf8)
        try archiveBytes.write(to: pkgStage.appendingPathComponent("release.zip"))
        let key = Curve25519.Signing.PrivateKey()
        let verifier = SystemHostUpdateSignatureVerifier(
            installationRootOverride: tempRoot.appendingPathComponent("stage-pkg", isDirectory: true),
            codeSignatureChecker: { _, _, _ in true }
        )
        let stagedResult = try verifier.verifyStagedUpdate(HostUpdateStagedVerificationInput(
            expectedVersion: target,
            expectedEdPublicKeyBase64: key.publicKey.rawRepresentation.base64EncodedString(),
            expectedEdSignatureBase64: key.signature(for: archiveBytes).base64EncodedString(),
            expectedArchiveSHA256: Data(SHA256.hash(data: archiveBytes)),
            hostBundleURL: hostBundleURL,
            hostBundleIdentifier: "uk.co.comonad.vetro.host",
            minimumModifiedAt: Date().addingTimeInterval(-10)
        ))
        #expect(stagedResult == .missingStagedArtifact)
    }

    @Test("Preflight verifier streams incremental download and extraction progress")
    func preflightVerifierStreamsIncrementalDownloadAndExtractionProgress() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-preflight-progress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let hostBundleURL = tempRoot.appendingPathComponent("VetroHost.app", isDirectory: true)
        let zipURL = try buildUnsignedHostZip(in: tempRoot)
        let zipBytes = try Data(contentsOf: zipURL)
        let key = Curve25519.Signing.PrivateKey()
        let request = try HostUpdatePreflightRequest(
            expectedVersion: target,
            fileURL: #require(URL(string: "https://vetro.comonad.co.uk/releases/VetroHost-1.0.2.zip")),
            expectedEdPublicKeyBase64: key.publicKey.rawRepresentation.base64EncodedString(),
            expectedEdSignatureBase64: key.signature(for: zipBytes).base64EncodedString(),
            hostBundleURL: hostBundleURL,
            hostBundleIdentifier: "uk.co.comonad.vetro.host"
        )
        let reported = Mutex<[(HostUpdatePreflightStage, UInt8)]>([])
        let verifier = SystemHostUpdateArchivePreflightVerifier(
            archiveDownloader: { _, destination, onProgress in
                onProgress(25)
                onProgress(75)
                return (try? FileManager.default.copyItem(at: zipURL, to: destination)) != nil
            },
            codeSignatureChecker: { _, _, _ in true }
        )
        let outcome = await verifier.downloadAndVerify(request) { stage, percent in
            reported.withLock { $0.append((stage, percent)) }
        }
        guard case let .verified(verifiedArchive) = outcome else {
            Issue.record("Expected verified preflight outcome")
            return
        }
        defer { verifiedArchive.cleanupStagingDirectory() }
        let snapshots = reported.withLock { $0 }
        #expect(snapshots.compactMap { $0.0 == .downloading ? $0.1 : nil } == [0, 25, 75, 100])
        #expect(snapshots.compactMap { $0.0 == .extracting ? $0.1 : nil } == [0, 50, 100])
    }
}

private extension HostRemoteUpdateSignatureTests {
    struct BundleSpec {
        let relativePath: String
        let id: String
        let version: String
        let build: String
    }

    struct StagedSignatureFixture {
        let tempRoot: URL
        let persistentRoot: URL
        let persistentTokenDir: URL
        let archiveURL: URL
        let archiveBytes: Data
        let archiveDigest: Data
        let validPubKey: String
        let validSig: String
        let target: HostUpdateVersionInfo
        let baseInput: HostUpdateStagedVerificationInput
    }

    func makeStagedSignatureFixture() throws -> StagedSignatureFixture {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-s2-sig-\(UUID().uuidString)", isDirectory: true)
        let stageDir = tempRoot.appendingPathComponent("STAGE0001", isDirectory: true)
        let persistentRoot = tempRoot.appendingPathComponent("PersistentDownloads", isDirectory: true)
        let persistentTokenDir = persistentRoot.appendingPathComponent("TOKEN1", isDirectory: true)
        let appContents = stageDir.appendingPathComponent("EXTR0001/VetroHost.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: appContents, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: persistentRoot, withIntermediateDirectories: true)

        let infoPlist: [String: Any] = [
            "CFBundleIdentifier": "uk.co.comonad.vetro.host",
            "CFBundleShortVersionString": "1.0.2",
            "CFBundleVersion": "10001002"
        ]
        try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
            .write(to: appContents.appendingPathComponent("Info.plist"))

        let archiveBytes = Data("signed-vetro-archive-payload".utf8)
        let archiveDigest = Data(SHA256.hash(data: archiveBytes))
        let archiveURL = stageDir.appendingPathComponent("release.zip")
        try archiveBytes.write(to: archiveURL)

        let signingKey = Curve25519.Signing.PrivateKey()
        let validSig = try signingKey.signature(for: archiveBytes).base64EncodedString()
        let validPubKey = signingKey.publicKey.rawRepresentation.base64EncodedString()
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let baseInput = HostUpdateStagedVerificationInput(
            expectedVersion: target,
            expectedEdPublicKeyBase64: validPubKey,
            expectedEdSignatureBase64: validSig,
            expectedArchiveSHA256: archiveDigest,
            hostBundleURL: Bundle.main.bundleURL,
            hostBundleIdentifier: "uk.co.comonad.vetro.host",
            minimumModifiedAt: Date().addingTimeInterval(-10)
        )
        return StagedSignatureFixture(
            tempRoot: tempRoot,
            persistentRoot: persistentRoot,
            persistentTokenDir: persistentTokenDir,
            archiveURL: archiveURL,
            archiveBytes: archiveBytes,
            archiveDigest: archiveDigest,
            validPubKey: validPubKey,
            validSig: validSig,
            target: target,
            baseInput: baseInput
        )
    }

    func buildUnsignedHostZip(in tempRoot: URL) throws -> URL {
        let appContents = tempRoot.appendingPathComponent("src/VetroHost.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: appContents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "uk.co.comonad.vetro.host",
            "CFBundleShortVersionString": "1.0.2",
            "CFBundleVersion": "10001002"
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: appContents.appendingPathComponent("Info.plist"))

        let zipURL = tempRoot.appendingPathComponent("VetroHost-1.0.2.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = [
            "-c", "-k", "--keepParent",
            tempRoot.appendingPathComponent("src/VetroHost.app").path,
            zipURL.path
        ]
        try ditto.run()
        ditto.waitUntilExit()
        #expect(ditto.terminationStatus == 0)
        return zipURL
    }

    func writeAppBundle(at url: URL, id: String, version: String, build: String) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": id,
            "CFBundleName": "VetroHost",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    func buildAmbiguousZip(in root: URL, entries: [BundleSpec]) throws -> URL {
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        for entry in entries {
            try writeAppBundle(
                at: srcDir.appendingPathComponent(entry.relativePath, isDirectory: true),
                id: entry.id,
                version: entry.version,
                build: entry.build
            )
        }
        let zipURL = root.appendingPathComponent("VetroHost-1.0.2.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", srcDir.path, zipURL.path]
        try ditto.run()
        ditto.waitUntilExit()
        #expect(ditto.terminationStatus == 0)
        return zipURL
    }

    func runPreflight(
        zipURL: URL,
        hostBundleURL: URL,
        target: HostUpdateVersionInfo
    ) async throws -> HostUpdatePreflightOutcome {
        let zipBytes = try Data(contentsOf: zipURL)
        let key = Curve25519.Signing.PrivateKey()
        let request = try HostUpdatePreflightRequest(
            expectedVersion: target,
            fileURL: #require(URL(string: "https://vetro.comonad.co.uk/releases/VetroHost-1.0.2.zip")),
            expectedEdPublicKeyBase64: key.publicKey.rawRepresentation.base64EncodedString(),
            expectedEdSignatureBase64: key.signature(for: zipBytes).base64EncodedString(),
            hostBundleURL: hostBundleURL,
            hostBundleIdentifier: "uk.co.comonad.vetro.host"
        )
        let verifier = SystemHostUpdateArchivePreflightVerifier(
            archiveDownloader: { _, destination, _ in
                (try? FileManager.default.copyItem(at: zipURL, to: destination)) != nil
            },
            codeSignatureChecker: { _, _, _ in true }
        )
        return await verifier.downloadAndVerify(request, onProgress: { _, _ in })
    }
}
