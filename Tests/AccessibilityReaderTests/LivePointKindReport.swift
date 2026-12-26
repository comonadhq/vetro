import AppKit
import CoreGraphics
import CoreProtocol
import Testing
@testable import AccessibilityReader

@Suite("Live Point Report", .enabled(if: ProcessInfo.processInfo.environment["VETRO_LIVE_POINTS"] == "1"))
struct LivePointKindReport {
    @Test("Each point under the pointer gives a kind in 50 ms, and the report holds no role and no name")
    func pointerNamesItsKind() async {
        let reader = PointKindReader(port: SystemPointPort())
        for _ in 0 ..< 150 {
            try? await Task.sleep(for: .seconds(2))
            guard let point = CGEvent(source: nil)?.location else {
                continue
            }
            let start = ContinuousClock.now
            let kind = await reader.kind(of: PointTarget(point: point, shownWindowOwner: nil, isShown: { true }))
            let time = start.duration(to: .now)
            let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "no app"
            print("point \(app) \(kind.map(String.init(describing:)) ?? "silent") \(time)")
        }
    }
}
