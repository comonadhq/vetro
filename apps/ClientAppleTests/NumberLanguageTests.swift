import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Numbers follow the language")
@MainActor
struct NumberLanguageTests {
    @Test(
        "Mac Resources shows each number in the form of the language [control:resource-number-language]",
        arguments: [
            ("en_GB", ["34.5%", "2d 0h 15m", "76%"]),
            ("de_DE", ["34,5\u{a0}%", "2d 0h 15min", "76\u{a0}%"]),
            ("ja_JP", ["34.5%", "2日0時間15分", "76%"])
        ]
    )
    func resourcesFollowTheLanguage(language: String, values: [String]) throws {
        let snapshot = try HostResourceSnapshot(
            cpuUsagePermille: 345,
            memoryUsedBytes: 1,
            memoryAvailableBytes: 1,
            memoryTotalBytes: 2,
            diskAvailableBytes: 1,
            diskTotalBytes: 2,
            uptimeSeconds: 173_759,
            battery: HostBatteryState(percent: 76, isCharging: false)
        )
        let rows = ResourceSheetFormatter.metrics(for: snapshot, locale: Locale(identifier: language))
        #expect(rows.filter { ["cpu", "uptime", "battery"].contains($0.id) }.map(\.value) == values)
    }

    @Test(
        "The zoom and the times of Diagnostics have the form of the language [control:client-number-language]",
        arguments: [("en_GB", ["1.3x", "2x", "1254.50 ms"]), ("de_DE", ["1,3x", "2x", "1254,50 ms"])]
    )
    func zoomAndTimesFollowTheLanguage(language: String, values: [String]) {
        let locale = Locale(identifier: language)
        #expect([
            ClientZoomPolicy.formatZoomLabel(1.25, locale: locale),
            ClientZoomPolicy.formatZoomLabel(1.99, locale: locale),
            DiagnosticsSettingsView.milliseconds(1254.5, locale: locale)
        ] == values)
    }
}
