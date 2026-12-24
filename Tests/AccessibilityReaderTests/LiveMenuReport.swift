import AppKit
import CoreProtocol
import Testing
@testable import AccessibilityReader

@Suite("Live Menu Report", .enabled(if: ProcessInfo.processInfo.environment["VETRO_LIVE_MENUS"] == "1"))
struct LiveMenuReport {
    @Test("Each open app answers a search in 1 second, and the report holds no menu title")
    func eachOpenAppAnswers() async throws {
        let webPage = try #require(URL(string: "https://example.com"))
        let browsers = Set(NSWorkspace.shared.urlsForApplications(toOpen: webPage))
        let reader = AccessibilityReader(port: SystemAccessibilityPort())
        for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular {
            guard let bundleID = running.bundleIdentifier, let url = running.bundleURL else {
                continue
            }
            let front = try FrontApp(
                processID: running.processIdentifier,
                app: MenuApp(bundleID: FrontmostAppBundleID(bundleID), name: bundleID),
                opensWebPages: browsers.contains(url)
            )
            let start = ContinuousClock.now
            let nothing = try await reader.searchMenus(for: MenuSearchText("no menu has these words"), in: front)
            let searchTime = start.duration(to: .now)
            guard case let .found(matches) = try await reader.searchMenus(for: MenuSearchText("e"), in: front) else {
                print("menus \(bundleID) no answer: \(String(describing: nothing))")
                continue
            }
            let middle = ContinuousClock.now
            var ready = 0
            for row in matches.rows {
                if case .ready = await reader.prepare(row.command, in: front) {
                    ready += 1
                }
            }
            let prepareTime = middle.duration(to: .now) / max(1, matches.rows.count)
            let on = matches.rows.filter(\.isAvailable).count
            let keys = matches.rows.filter { $0.shortcut != nil }.count
            print(
                "menus \(bundleID) browser=\(front.opensWebPages) search=\(searchTime) prepare=\(prepareTime) "
                    + "rows=\(matches.rows.count) on=\(on) ready=\(ready) keys=\(keys) more=\(matches.hasMore)"
            )
            #expect(searchTime < .seconds(1))
            #expect(ready == on)
        }
    }
}
