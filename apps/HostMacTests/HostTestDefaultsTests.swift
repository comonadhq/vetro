import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@Suite("The settings of the Host tests")
@MainActor
struct HostTestDefaultsTests {
    private static let testSuitePrefixes = [
        "vetro-host-tailnet-tests-",
        "remote-setup-",
        "settings-launch-",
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
            HostSharingSettings(defaults: defaults).setWish(.on)
            _ = HostAppBootstrap.makeInitialController(
                environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
                liveDefaults: defaults
            )
        }

        let after = try vetrosTestPlistFilesInPreferences()
        let leaked = after.subtracting(before).sorted()
        #expect(leaked.isEmpty, "Leaked Host test plist files: \(leaked)")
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
