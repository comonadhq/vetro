import CoreGraphics
import Synchronization
import Testing
@testable import VetroHost

extension DesktopAskTests {
    enum LabelScenario: CaseIterable { case unique, duplicate, off, denied, hidden, lostFocus, named }

    @Test("Button images can provide a local hint but never permission to press", arguments: LabelScenario.allCases)
    func imageHint(_ sample: LabelScenario) async throws {
        let label = FakePart.button("").placed(x: 50, y: 40)
        var items = [label]
        if sample == .duplicate { items.append(.button("").placed(x: 200, y: 40)) }
        if sample == .named { items.append(.button("Preview").placed(x: 200, y: 40)) }
        windows.show([.window("Letter", items)])
        if sample == .hidden { windows.cover() }
        let reads = LabelReads()
        let boxes = items.compactMap(\.frame)
        let reader = DesktopButtonLabels { [power] name, box, _, allowed in
            #expect(name == "Preview" && allowed())
            #expect(boxes.contains(box))
            reads.count.withLock { $0 += 1 }
            if sample == .lostFocus { power.setScreenLocked(true) }
            return true
        }
        let mac = try makeMac(labels: reader, screenGranted: sample != .denied)
        mac.turnAsk(true)
        mac.readAskButtonLabels(sample != .off)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Preview"
        await desktop.find(on: mac)
        if sample == .unique {
            let frame = try #require(label.frame)
            #expect(desktop.phase == .label("Preview", frame))
            await desktop.approve(on: mac)
            mac.readAskButtonLabels(false)
            #expect(desktop.phase == .ended(.stopped))
        } else if case .label = desktop.phase {
            Issue.record("An unverified label was shown")
        }
        let count = reads.count.withLock { $0 }
        switch sample {
        case .unique, .lostFocus: #expect(count == 1)
        case .duplicate: #expect(count == 2)
        default: #expect(count == 0)
        }
        #expect(windows.pressed.isEmpty)
    }
}

private final class LabelReads: Sendable {
    let count = Mutex(0)
}
