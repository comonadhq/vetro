import Foundation
import Testing
@testable import VetroHost

@Suite("HostMac Settings window panes")
@MainActor
struct HostSettingsPaneTests {
    @Test(
        "The sidebar search keeps each pane whose title or keyword holds the query, in pane order",
        arguments: [
            ("", HostSettingsSearchResult.panes([.remoteAccess, .devices, .general, .permissions])),
            ("updat", .panes([.general])),
            ("perm", .panes([.permissions])),
            ("zzz", .noMatch("No Results for “zzz”"))
        ] as [(String, HostSettingsSearchResult)]
    )
    func searchKeepsMatchingPanesInOrder(query: String, expected: HostSettingsSearchResult) {
        #expect(HostSettingsPane.search(query) == expected)
    }

    @Test("A first launch with no remote route opens Settings at Remote Access, and a saved route opens nothing")
    func firstLaunchWithNoRemoteRouteOpensRemoteAccess() throws {
        let suiteName = "settings-launch-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let savedStore = HostCloudflareConfigStore(backend: InMemoryHostCFKeychain())
        try savedStore.save(
            config: HostCloudflareNamedConfig(hostname: "mac.example.com"),
            tunnelToken: "cf-secret-token"
        )
        let savedRouteHost = makeRemoteSetupHost(hostTailnet: nil, cloudflareConfigStore: savedStore)
        let newHost = makeRemoteSetupHost(
            hostTailnet: nil,
            cloudflareConfigStore: HostCloudflareConfigStore(backend: InMemoryHostCFKeychain())
        )

        let launchPanes = [savedRouteHost, newHost].map { host in
            HostSettingsPane.firstLaunchPane(for: host, environment: [:], userDefaults: defaults)
        }

        #expect(launchPanes == [nil, .remoteAccess])
    }
}
