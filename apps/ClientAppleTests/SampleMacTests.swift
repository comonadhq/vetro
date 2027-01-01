import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The step of the sample Mac")
struct SampleMacTests {
    private static let budgetTitle = CGPoint(x: 940, y: 250)
    private static let budgetPage = CGPoint(x: 1000, y: 600)
    private static let secondTask = CGPoint(x: 120, y: 480)

    @Test("A click brings a window to the front, and a click on a task turns its tick [control:sample-mac-click]")
    func clickShowsAndTicks() {
        let start = SampleMac()
        #expect(start.desktop.order.last == .tripPlan)
        let shown = click(start, at: Self.budgetPage)
        #expect(shown.desktop.order == [.photos, .tripPlan, .budget])

        let off = click(shown, at: Self.secondTask)
        #expect(off.desktop.order.last == .tripPlan)
        #expect(off.desktop.done == [0])
        #expect(click(off, at: Self.secondTask).desktop.done == [0, 1])
        #expect(off.refusals == 0)
    }

    @Test("A drag moves the window that it holds, and a release lets go [control:sample-mac-drag]", arguments: [
        budgetTitle, budgetPage
    ])
    func dragMovesTheWindow(start: CGPoint) {
        let held = SampleMac().after(button(true, at: start))
        let moved = held.after(move(to: CGPoint(x: start.x - 100, y: start.y - 50)))
        #expect(isNear(moved.desktop.frame(of: .budget).origin, CGPoint(x: 420, y: 186)))
        #expect(isNear(moved.pointer, CGPoint(x: start.x - 100, y: start.y - 50)))

        let free = moved.after(button(false, at: moved.pointer)).after(move(to: .zero))
        #expect(free.desktop.frame(of: .budget) == moved.desktop.frame(of: .budget))
        #expect(free.desktop.frame(of: .tripPlan) == SampleDesktop.Window.tripPlan.frame)
    }

    @Test("A place that the drawing cannot do counts as a refusal [control:sample-mac-refusal]")
    func refusedPlacesCount() {
        let places = [
            CGPoint(x: 90, y: 12), CGPoint(x: 600, y: 700), CGPoint(x: 68, y: 85), CGPoint(x: 580, y: 85)
        ]
        for place in places {
            let next = click(SampleMac(), at: place)
            #expect(next.refusals == 1, "\(place)")
            #expect(next.desktop == SampleDesktop(), "\(place)")
        }
        #expect(click(SampleMac(), at: CGPoint(x: 20, y: 740)).refusals == 0)

        let refused: [InputEvent] = [
            .pointerButton(button: .right, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
            .systemAction(.missionControl), .contentZoom(phase: .began, magnificationDelta: 0),
            key(MacKeycodeMap.escape), key(MacKeycodeMap.leftArrow), key(MacKeycodeMap.keyC, [.command])
        ]
        for event in refused {
            #expect(SampleMac().after(event).refusals == 1, "\(event)")
        }
        let quiet: [InputEvent] = [
            .pointerButton(button: .right, isDown: false, normalizedX: 0.5, normalizedY: 0.5),
            .contentZoom(phase: .changed, magnificationDelta: 0.2), key(MacKeycodeMap.command, [.command]),
            .key(scancode: MacKeycodeMap.escape, isDown: false, modifiers: [])
        ]
        for event in quiet {
            #expect(SampleMac().after(event).refusals == 0, "\(event)")
        }
    }

    @Test("Keys, spoken words and Return write into the list [control:sample-mac-text]")
    func textBecomesATask() {
        var mac = click(SampleMac(), at: Self.budgetPage)
        mac = mac.after(key(MacKeycodeMap.keyB, [.shift])).after(key(MacKeycodeMap.keyY))
        mac = mac.after(key(MacKeycodeMap.space)).after(key(0x12)).after(key(0x12, [.shift]))
        #expect(mac.desktop.typed == "By 1!")
        #expect(mac.desktop.order.last == .tripPlan)
        mac = mac.after(key(MacKeycodeMap.deleteBackward)).after(.dictatedText(" new\nmap"))
        #expect(mac.desktop.typed == "By 1 new map")
        #expect(mac.after(.typedText("s", deleting: 3)).desktop.typed == "By 1 new s")

        let kept = mac.after(key(MacKeycodeMap.returnKey))
        #expect(kept.desktop.tasks.last == "By 1 new map")
        #expect(kept.desktop.typed.isEmpty)
        #expect(!kept.desktop.done.contains(3))
        #expect(kept.after(key(MacKeycodeMap.returnKey)).desktop.tasks.count == 4)

        let full = (0 ..< 5).reduce(SampleMac()) { mac, _ in
            mac.after(.dictatedText("one")).after(key(MacKeycodeMap.returnKey))
        }
        #expect(full.desktop.tasks.count == SampleDesktop.mostTasks)
        #expect(full.desktop.typed == "oneone")
        #expect(full.refusals == 2)
        #expect(SampleMac().after(key(MacKeycodeMap.space)).after(key(MacKeycodeMap.returnKey)).desktop.typed.isEmpty)
        let long = SampleMac().after(.dictatedText(String(repeating: "a", count: 390) + "end of the line"))
        #expect(long.desktop.typed.count == SampleMac.longestLine)
        #expect(long.desktop.typed.hasSuffix("end of the line"))
    }

    @Test(
        "A scroll shows the end of the page, and the line of a person stays in view [control:sample-mac-scroll]"
    )
    func scrollMovesThePage() {
        let over = SampleMac().after(move(to: CGPoint(x: 300, y: 400)))
        let down = over.after(.scroll(deltaX: 0, deltaY: -120, isPrecise: true))
        #expect(down.desktop.scroll == 120)
        #expect(down.after(.scroll(deltaX: 0, deltaY: 500, isPrecise: true)).desktop.scroll == 0)
        let end = over.after(.scroll(deltaX: 0, deltaY: -9000, isPrecise: true))
        #expect(end.desktop.scroll == end.desktop.longestScroll)
        #expect(end.desktop.scroll > 200)

        let elsewhere = SampleMac().after(move(to: Self.budgetPage))
        #expect(elsewhere.after(.scroll(deltaX: 0, deltaY: -120, isPrecise: true)).desktop.scroll == 120)
        let far = SampleMac().after(.dictatedText(String(repeating: "water the plants ", count: 23)))
        let page = SampleDesktop.Window.tripPlan.frame
        #expect(far.desktop.lastLine.upperBound - far.desktop.scroll <= page.maxY)
        #expect(end.after(key(MacKeycodeMap.keyA)).desktop.lastLine.lowerBound > end.desktop.scroll)
    }

    @Test("The point under the finger says if a slide moves or scrolls [control:sample-mac-kind]")
    func kindOfAPoint() {
        let mac = SampleMac()
        #expect(mac.kind(at: Self.budgetTitle) == .handle)
        #expect(mac.kind(at: Self.budgetPage) == .page)
        #expect(mac.kind(at: Self.secondTask) == .page)
        for place in [CGPoint(x: 20, y: 740), CGPoint(x: 90, y: 12), CGPoint(x: 600, y: 700), CGPoint(x: 68, y: 85)] {
            #expect(mac.kind(at: place) == .unknown, "\(place)")
        }
    }

    @Test("Text and as many deletes give the line back [control:sample-mac-undo]")
    func deletesUndoText() {
        for text in ["a", "Sonnenöl", "👩‍👩‍👧 é", "日本", ""] {
            let start = SampleMac().after(.dictatedText("Keep "))
            let written = start.after(.typedText(text))
            let back = (0 ..< text.count).reduce(written) { mac, _ in mac.after(key(MacKeycodeMap.deleteBackward)) }
            #expect(back.desktop.typed == "Keep ", "\(text)")
        }
    }

    @Test("No input breaks the desktop, also with wrong numbers [control:sample-mac-law]")
    func anyInputKeepsTheDesktopWhole() {
        var numbers = SeededNumbers(seed: 20_261_231)
        var mac = SampleMac()
        for step in 0 ..< (FullRun.isOn ? 2000 : 200) {
            let event = Self.event(&numbers)
            let next = mac.after(event)
            let faults = Self.faults(of: next, after: mac)
            if !faults.isEmpty {
                Issue.record("\(step) \(event): \(faults)")
            }
            mac = next
        }
    }

    private static func faults(of next: SampleMac, after mac: SampleMac) -> [String] {
        let desktop = next.desktop
        let screen = CGRect(origin: .zero, size: SampleDesktop.size).insetBy(dx: -1, dy: -1)
        let desk = CGRect(x: 0, y: 30, width: 1200, height: 720)
        let lostTitles = SampleDesktop.Window.allCases.filter { window in
            let frame = desktop.frame(of: window)
            let shown = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 46).intersection(desk)
            return shown.width < SampleMac.reachableTitle - 0.01 || shown.height < 45.9
        }
        let rules: [String: Bool] = [
            "order": desktop.order.count == 3 && Set(desktop.order) == Set(SampleDesktop.Window.allCases),
            "scroll": (0 ... desktop.longestScroll).contains(desktop.scroll),
            "tasks": desktop.tasks.count <= SampleDesktop.mostTasks,
            "refusals": next.refusals >= mac.refusals,
            "pointer": screen.contains(next.pointer),
            "titles": lostTitles.isEmpty
        ]
        return rules.filter { !$0.value }.keys.sorted()
    }

    private static func event(_ numbers: inout SeededNumbers) -> InputEvent {
        func share() -> Float {
            switch numbers.next() % 12 {
            case 0: .nan
            case 1: .infinity
            case 2: -3
            default: Float(numbers.next() % 1201) / 1000 - 0.1
            }
        }
        switch numbers.next() % 9 {
        case 0, 1: return .pointerMove(normalizedX: share(), normalizedY: share())
        case 2: return .pointerButton(button: .left, isDown: true, normalizedX: share(), normalizedY: share())
        case 3: return .pointerButton(button: .left, isDown: false, normalizedX: share(), normalizedY: share())
        case 4: return .scroll(deltaX: 0, deltaY: share() * 400, isPrecise: true)
        case 5: return .key(scancode: UInt16(numbers.next() % 140), isDown: true, modifiers: [])
        case 6: return .typedText("word ", deleting: UInt16(numbers.next() % 900))
        case 7: return .dictatedText(String(repeating: "far away ", count: Int(numbers.next() % 60)))
        default: return .key(scancode: MacKeycodeMap.returnKey, isDown: true, modifiers: [])
        }
    }

    private func isNear(_ one: CGPoint, _ other: CGPoint) -> Bool {
        abs(one.x - other.x) < 0.01 && abs(one.y - other.y) < 0.01
    }

    private func click(_ mac: SampleMac, at point: CGPoint) -> SampleMac {
        mac.after(button(true, at: point)).after(button(false, at: point))
    }

    private func move(to point: CGPoint) -> InputEvent {
        .pointerMove(normalizedX: Float(point.x / 1200), normalizedY: Float(point.y / 750))
    }

    private func button(_ isDown: Bool, at point: CGPoint) -> InputEvent {
        .pointerButton(
            button: .left,
            isDown: isDown,
            normalizedX: Float(point.x / 1200),
            normalizedY: Float(point.y / 750)
        )
    }

    private func key(_ scancode: UInt16, _ modifiers: KeyModifiers = []) -> InputEvent {
        .key(scancode: scancode, isDown: true, modifiers: modifiers)
    }
}

private struct SeededNumbers: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
}
