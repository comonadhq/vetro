import CoreProtocol
import CryptoKit
import Foundation
import Testing
@testable import VetroHost

@MainActor
@Suite("Host Remote Update Round 6 Hardening", .serialized)
struct HostRemoteUpdateHardeningTests {
    @Test("Archive selector scans hidden entries and rejects hidden decoys or hidden-only targets")
    func archiveSelectorRejectsHiddenEntryAndHiddenOnlyArchives() throws {
        let tempRoot = try makeTempDir(tag: "s2-hidden")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let hostBundleURL = tempRoot.appendingPathComponent("VetroHost.app", isDirectory: true)
        try writeAppBundle(at: hostBundleURL, id: "uk.co.comonad.vetro.host", version: "1.0.0", build: "10000999")

        let hiddenExtract = tempRoot.appendingPathComponent("hidden-extract", isDirectory: true)
        try writeAppBundle(
            at: hiddenExtract.appendingPathComponent("VetroHost.app", isDirectory: true),
            id: "uk.co.comonad.vetro.host",
            version: "1.0.2",
            build: "10001002"
        )
        try writeAppBundle(
            at: hiddenExtract.appendingPathComponent(".hidden/VetroHost.app", isDirectory: true),
            id: "com.evil.shadow",
            version: "1.0.2",
            build: "10001002"
        )
        #expect(SystemHostUpdateSignatureVerifier.resolveUniqueSparkleAppBundle(
            in: hiddenExtract,
            hostBundleURL: hostBundleURL,
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedVersion: target
        ) == nil)

        let onlyHiddenExtract = tempRoot.appendingPathComponent("only-hidden", isDirectory: true)
        try writeAppBundle(
            at: onlyHiddenExtract.appendingPathComponent(".hidden/VetroHost.app", isDirectory: true),
            id: "uk.co.comonad.vetro.host",
            version: "1.0.2",
            build: "10001002"
        )
        #expect(SystemHostUpdateSignatureVerifier.resolveUniqueSparkleAppBundle(
            in: onlyHiddenExtract,
            hostBundleURL: hostBundleURL,
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedVersion: target
        ) == nil)
    }

    @Test("Archive selector rejects shallow NSBundle decoys and SUBundleName decoys")
    func archiveSelectorRejectsShallowNSBundleAndSUBundleNameDecoys() throws {
        let tempRoot = try makeTempDir(tag: "s2-shallow")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let hostBundleURL = tempRoot.appendingPathComponent("VetroHost.app", isDirectory: true)
        try writeAppBundle(
            at: hostBundleURL,
            id: "uk.co.comonad.vetro.host",
            version: "1.0.0",
            build: "10000999",
            extraInfo: ["SUBundleName": "Vetro"]
        )

        let shallowExtract = tempRoot.appendingPathComponent("shallow-extract", isDirectory: true)
        try writeAppBundle(
            at: shallowExtract.appendingPathComponent("VetroHost.app", isDirectory: true),
            id: "uk.co.comonad.vetro.host",
            version: "1.0.2",
            build: "10001002"
        )
        let shallowDecoy = shallowExtract.appendingPathComponent("decoy", isDirectory: true)
        try FileManager.default.createDirectory(at: shallowDecoy, withIntermediateDirectories: true)
        let shallowPlist: [String: Any] = [
            "CFBundleIdentifier": "uk.co.comonad.vetro.host",
            "CFBundleShortVersionString": "1.0.2",
            "CFBundleVersion": "10001002"
        ]
        try PropertyListSerialization.data(fromPropertyList: shallowPlist, format: .xml, options: 0)
            .write(to: shallowDecoy.appendingPathComponent("Info.plist"))
        #expect(SystemHostUpdateSignatureVerifier.resolveUniqueSparkleAppBundle(
            in: shallowExtract,
            hostBundleURL: hostBundleURL,
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedVersion: target
        ) == nil)

        let subNameExtract = tempRoot.appendingPathComponent("subname-extract", isDirectory: true)
        try writeAppBundle(
            at: subNameExtract.appendingPathComponent("VetroHost.app", isDirectory: true),
            id: "uk.co.comonad.vetro.host",
            version: "1.0.2",
            build: "10001002"
        )
        try Data("decoy-file".utf8).write(to: subNameExtract.appendingPathComponent("Vetro.app"))
        #expect(SystemHostUpdateSignatureVerifier.resolveUniqueSparkleAppBundle(
            in: subNameExtract,
            hostBundleURL: hostBundleURL,
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedVersion: target
        ) == nil)
    }
}

private extension HostRemoteUpdateHardeningTests {
    func makeTempDir(tag: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-r6-\(tag)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func writeAppBundle(
        at url: URL,
        id: String,
        version: String,
        build: String,
        extraInfo: [String: Any] = [:]
    ) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundleIdentifier": id,
            "CFBundleName": "VetroHost",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build
        ]
        for (key, value) in extraInfo {
            plist[key] = value
        }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }
}
