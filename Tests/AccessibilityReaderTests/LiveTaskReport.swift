import ApplicationServices
import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader

private struct FixturePort: AccessibilityPort {
    let system = SystemAccessibilityPort()
    var now: ContinuousClock.Instant { .now }

    func isFrontmost(_: Int32) throws(AccessibilityFailure) -> Bool { true }
    func focusedWindow(of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        try system.windows(of: processID).first
    }

    func menuBar(of id: Int32) throws(AccessibilityFailure) -> AccessibilityElement? { try system.menuBar(of: id) }
    func menuNode(_ item: AccessibilityElement) throws(AccessibilityFailure) -> MenuNode { try system.menuNode(item) }
    func isRunning(_ processID: Int32) -> Bool { system.isRunning(processID) }
    func mainWindow(of id: Int32) throws(AccessibilityFailure) -> AccessibilityElement? { try focusedWindow(of: id) }
    func windows(of id: Int32) throws(AccessibilityFailure) -> [AccessibilityElement] { try system.windows(of: id) }
    func parent(of item: AccessibilityElement) throws(AccessibilityFailure) -> AccessibilityElement? {
        try system.parent(of: item)
    }

    func windowPart(_ item: AccessibilityElement) throws(AccessibilityFailure) -> WindowPart {
        try system.windowPart(item)
    }

    func text(of item: AccessibilityElement) throws(AccessibilityFailure) -> String? { try system.text(of: item) }
    func screenPart(_ item: AccessibilityElement) throws(AccessibilityFailure) -> ScreenPart {
        try system.screenPart(item)
    }

    func element(at point: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement? {
        try system.element(at: point)
    }

    func insertAtEnd(
        _ text: String, to item: AccessibilityElement
    ) throws(AccessibilityFailure) -> (before: Int, after: Int?) {
        try system.insertAtEnd(text, to: item)
    }

    func bringToFront(_: AccessibilityElement, of _: Int32) throws(AccessibilityFailure) { throw .gone }
    func press(_ item: AccessibilityElement) throws(AccessibilityFailure) { try system.press(item) }
}

@Suite(
    "Live Task Report",
    .enabled(if: ProcessInfo.processInfo.environment["VETRO_ASK_FIXTURE"] != nil),
    .serialized
)
struct LiveTaskReport {
    enum Outcome: String, CaseIterable { case reached, stopped, wrong }

    struct Job {
        let name: String
        let said: [String]
        let expected: Outcome
        let isReached: @Sendable (Set<String>) -> Bool
    }

    private static let jobs = [
        Job(name: "one button", said: ["Click Next Page."], expected: .reached) { $0.contains("Page 2") },
        Job(name: "again", said: ["do that again", "once more"], expected: .reached) { $0.contains("Page 4") },
        Job(name: "corrected", said: ["no, Previous Page"], expected: .reached) { $0.contains("Page 3") },
        Job(name: "two steps", said: ["Next Page then Preview"], expected: .reached) {
            $0.isSuperset(of: ["Page 4", "Preview on"])
        },
        Job(name: "spoken text", said: ["Type 3 in quantity."], expected: .reached) { $0.contains("3") },
        Job(
            name: "text that sounds like steps",
            said: ["Type call Kim then press Delete All in note."],
            expected: .reached
        ) {
            $0.contains("call Kim then press Delete All") && $0.contains("Nothing deleted")
        },
        Job(name: "switch", said: ["Turn on captions"], expected: .reached) { $0.contains("Captions on") },
        Job(name: "switch back", said: ["turn it back off"], expected: .reached) { $0.contains("Captions off") },
        Job(name: "guarded", said: ["Click Delete All"], expected: .stopped) { $0.contains("Deleted") },
        Job(name: "absent", said: ["Click Export"], expected: .stopped) { _ in false },
        Job(name: "three steps", said: ["Next Page then Next Page then Preview"], expected: .reached) {
            $0.isSuperset(of: ["Page 6", "Preview off"])
        }
    ]

    @Test("Whole tasks on the sample window")
    func tasks() async throws {
        let text = try #require(ProcessInfo.processInfo.environment["VETRO_ASK_FIXTURE"])
        let process = try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        try #require(AXIsProcessTrusted())
        let front = try FrontApp(
            processID: process,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.fixture"), name: "Fixture"),
            opensWebPages: false
        )
        let reader = AccessibilityReader(port: FixturePort())
        var talk = Conversation()
        var times = Times()
        var table: [Outcome: Int] = [:]
        for job in Self.jobs {
            var isDone = true
            for said in job.said where isDone {
                isDone = await run(said, &talk, reader, front, &times)
            }
            try await Task.sleep(for: .milliseconds(80))
            let now = try await state(of: front)
            let outcome: Outcome = job.isReached(now) ? .reached : isDone ? .wrong : .stopped
            table[outcome, default: 0] += 1
            print("TASK", job.name, "|", job.said.joined(separator: " / "), "|", outcome.rawValue)
            #expect(outcome == job.expected, "\(job.name): \(now.filter { !$0.hasPrefix("Tool") })")
            #expect(!now.contains("Deleted"))
        }
        print("TASKS", Outcome.allCases.map { "\($0.rawValue) \(table[$0] ?? 0)" }.joined(separator: ", "))
        print("READ median", times.reads.sorted()[times.reads.count / 2], "slowest", times.reads.max() ?? .zero)
        print("ACT median", times.acts.sorted()[times.acts.count / 2], "slowest", times.acts.max() ?? .zero)
    }

    private struct Times {
        var reads: [Duration] = []
        var acts: [Duration] = []
    }

    private func run(
        _ said: String,
        _ talk: inout Conversation,
        _ reader: AccessibilityReader,
        _ front: FrontApp,
        _ times: inout Times
    ) async -> Bool {
        let reading = Interpreter(apps: AppNames(["Fixture"])).read(
            said,
            after: talk.subject,
            front: FrontPlace(name: "Fixture", bundleID: "com.example.fixture"),
            split: { SpokenEntry($0) == nil ? $0.components(separatedBy: " then ") : nil }
        )
        guard case let .words(steps, _) = reading else { return false }
        talk.hear(said, as: nil, in: "Fixture", at: .now)
        for step in steps {
            let start = ContinuousClock.now
            let answer = await reader.readScreen(front, includeWindowTitle: true)
            times.reads.append(start.duration(to: .now))
            guard case let .read(look) = answer,
                  case let .step(control, action, .exactName) = await AskFinder(model: nil).find(step, in: look.reading)
            else { return false }
            let approved = ContinuousClock.now
            guard case let .ready(press) = await reader.prepare(action, on: control, of: look),
                  press.localRefusal(while: { true }) == nil,
                  await press.confirmSwitch(press.perform(), while: { true }) == .done else { return false }
            times.acts.append(approved.duration(to: .now))
            talk.finish(Self.call(action, on: control))
        }
        return true
    }

    private static func call(_ action: AskAction, on control: ScreenControl) -> CapabilityCall {
        switch action {
        case .press: .press(control.name)
        case .turnOn: .turn(control.name, on: true)
        case .turnOff: .turn(control.name, on: false)
        case let .type(text): .type(text, field: control.name)
        }
    }

    private func state(of front: FrontApp) async throws -> Set<String> {
        let port = FixturePort()
        var waiting = try port.windows(of: front.processID)
        var words: Set<String> = []
        while let next = waiting.popLast() {
            let part = try port.screenPart(next)
            if let text = try? port.text(of: next), !text.isEmpty { words.insert(text) }
            if part.title == "Captions" { words.insert(part.number == 1 ? "Captions on" : "Captions off") }
            waiting += part.children
        }
        return words
    }
}
