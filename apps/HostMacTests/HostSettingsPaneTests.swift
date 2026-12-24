import Foundation
import Testing
@testable import VetroHost

@Suite("HostMac Settings window panes")
@MainActor
struct HostSettingsPaneTests {
    @Test(
        "The search keeps each pane whose title or keyword holds the query, in order [control:settings-pane-search]",
        arguments: [
            ("", HostSettingsSearchResult.panes([.remoteAccess, .devices, .general, .permissions])),
            ("updat", .panes([.general])),
            ("perm", .panes([.permissions])),
            ("App Management", .panes([.permissions])),
            ("zzz", .noMatch("No Results for “zzz”"))
        ] as [(String, HostSettingsSearchResult)]
    )
    func searchKeepsMatchingPanesInOrder(query: String, expected: HostSettingsSearchResult) {
        #expect(HostSettingsPane.search(query) == expected)
    }

    @Test("A first launch opens Remote Access only when no remote route is saved [control:settings-first-launch]")
    func firstLaunchWithNoRemoteRouteOpensRemoteAccess() throws {
        try withPrivateTestDefaults(prefix: "settings-launch") { defaults in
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

            let launchPanes = [savedRouteHost, newHost, newHost].map { host in
                HostSettingsPane.firstLaunchPane(for: host, environment: [:], userDefaults: defaults)
            }

            #expect(launchPanes == [nil, .remoteAccess, nil])
        }
    }
}
