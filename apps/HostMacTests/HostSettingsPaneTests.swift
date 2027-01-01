import Foundation
import Testing
@testable import VetroHost

@Suite("HostMac Settings window panes")
@MainActor
struct HostSettingsPaneTests {
    @Test(
        "The search keeps each pane and each function whose name holds the query [control:settings-pane-search]",
        arguments: [
            ("", HostSettingsSearchResult.panes([
                .remoteAccess, .devices, .ask, .approvals, .general, .permissions
            ])),
            ("updat", .found(panes: [], functions: [.macAppUpdate, .updateChannel, .askAdvanced])),
            ("perm", .found(panes: [.permissions], functions: [])),
            ("approva", .found(panes: [.approvals], functions: [.askApproval])),
            ("App Management", .found(panes: [], functions: [.appManagement])),
            ("zzz", .noMatch("No Results for “zzz”"))
        ] as [(String, HostSettingsSearchResult)]
    )
    func searchKeepsMatchingPanesInOrder(query: String, expected: HostSettingsSearchResult) {
        #expect(HostSettingsPane.search(query) == expected)
    }
}
