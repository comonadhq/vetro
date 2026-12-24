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
}
