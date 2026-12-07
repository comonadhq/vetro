import Foundation
import Testing
import TransportCore
@testable import VetroHost

@Suite("HostMac Test Defaults Plist Cleanup")
@MainActor
struct HostDefaultsCleanupTests {
    private static let testSuitePrefixes = [
        "vetro-host-tailnet-tests-",
        "remote-setup-",
        "settings-launch-",
        "uk.co.comonad.vetro.host.test-host",
        "vetro-screen-"
    ]

    @Test(
        "Host test defaults helpers leave zero plist files in Preferences [control:host-tests-leave-zero-plists]"
    )
    func hostTestDefaultsHelpersLeaveZeroPlists() throws {
        let before = try vetrosTestPlistFilesInPreferences()

        let privateSettings = makePrivateHostTailnetSettings()
        privateSettings.setHasStoredSignIn(true)
        try privateSettings.setNodeName(TailnetNodeName(validating: "private-vetro"))

        let isolatedSettings = try makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        try isolatedSettings.setNodeName(TailnetNodeName(validating: "isolated-vetro"))

        _ = try RemoteAccessFixture.signedIn.makeHost()

        try withPrivateTestDefaults(prefix: "remote-setup") { defaults in
            let host = makeRemoteSetupHost(hostTailnet: nil)
            _ = HostAppBootstrap.claimFirstLaunchRemoteSetup(
                for: host,
                environment: [:],
                userDefaults: defaults
            )
            _ = HostSettingsPane.firstLaunchPane(for: host, environment: [:], userDefaults: defaults)
            _ = HostAppBootstrap.makeInitialController(
                environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
                liveDefaults: defaults
            )
        }

        let after = try vetrosTestPlistFilesInPreferences()
        let leaked = after.subtracting(before).sorted()
        #expect(leaked.isEmpty, "Leaked Host test plist files: \(leaked)")
    }

    @Test("Two private Host tailnet settings instances never share values")
    func privateHostTailnetSettingsStayIsolated() throws {
        let first = try makeIsolatedHostTailnetSettings()
        let second = try makeIsolatedHostTailnetSettings()

        first.setHasStoredSignIn(true)
        try first.setNodeName(TailnetNodeName(validating: "first-mac-vetro"))

        #expect(first.hasStoredSignIn)
        #expect(first.nodeName?.rawValue == "first-mac-vetro")
        #expect(second.hasStoredSignIn == false)
        #expect(second.nodeName == nil)
    }

    @Test("Zero HostMacTests source files touch the standard defaults suite")
    func zeroHostTestFilesReferenceStandardDefaults() throws {
        let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let forbidden = "UserDefaults." + "standard"
        let enumerator = try #require(FileManager.default.enumerator(
            at: testsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey]
        ))
        var offenders: [String] = []
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            if source.contains(forbidden) {
                offenders.append(fileURL.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty, "Host tests touching standard defaults: \(offenders)")
    }

    private func vetrosTestPlistFilesInPreferences() throws -> Set<String> {
        let prefsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: prefsDir.path)
        return Set(files.filter { name in
            name.hasSuffix(".plist") && Self.testSuitePrefixes.contains { name.hasPrefix($0) }
        })
    }
}
