import AskModelApple
import Foundation
import Testing
@testable import Commander

@Suite(
    "Command model report",
    .enabled(if: ProcessInfo.processInfo.environment["VETRO_LIVE_COMMANDER"] != nil),
    .serialized
)
struct CommanderReport {
    struct Goal {
        let words: String
        let plan: [CapabilityCall]?
    }

    private static let left = CapabilityCall.place(WindowSpot(.left))
    private static let right = CapabilityCall.place(WindowSpot(.right))
    private static let fill = CapabilityCall.place(WindowSpot(.fill))
    private static let read = CapabilityCall.read("Read this window")

    private static let goals = [
        Goal(
            words: "I want my calendar next to my notes",
            plan: [.openApp("Calendar"), left, .openApp("Notes"), right]
        ),
        Goal(words: "Notes at the left and Safari at the right please", plan: [
            .openApp("Notes"), left, .openApp("Safari"), right
        ]),
        Goal(words: "let me see mail over the whole screen", plan: [.openApp("Mail"), fill]),
        Goal(words: "bring up the calendar with this week", plan: [.openApp("Calendar"), .press("Week")]),
        Goal(words: "I need to look at Safari now", plan: [.openApp("Safari")]),
        Goal(words: "get me to my notes", plan: [.openApp("Notes")]),
        Goal(words: "what does the page in Safari say, read it", plan: [.openApp("Safari"), read]),
        Goal(words: "have Preview big and then tell me what it says", plan: [.openApp("Preview"), fill, read]),
        Goal(words: "check whether new mail came in", plan: [.openApp("Mail"), .menu("Get All New Mail")]),
        Goal(words: "show the month in Calendar on the left side", plan: [.openApp("Calendar"), .press("Month"), left]),
        Goal(words: "move Notes to the other desktop and lock the Mac", plan: nil),
        Goal(words: "make Safari dark", plan: nil),
        Goal(words: "ask Calendar when I am free and tell Notes", plan: nil),
        Goal(words: "Kalender links und Notizen rechts", plan: nil),
        Goal(words: "put Preview on the right side of the screen", plan: [.openApp("Preview"), right]),
        Goal(words: "a new Finder window for my downloads", plan: [
            .openApp("Finder"), .menu("New Finder Window"), .menu("Downloads")
        ])
    ]

    @Test("The built-in model plans goals with several apps")
    func builtIn() async throws {
        let model = BuiltInAskModel()
        try #require(model.state == .ready)
        let apps = AppNames(["Notes", "Calendar", "Safari", "Mail", "Preview", "Finder"])
        let front = FrontPlace(name: "Letter", bundleID: "com.example.letter")
        let commander = ChainCommander([
            RuleCommander(), ModelCommander { try await model.plan(for: $0, options: $1) }
        ])
        var table: [String: Int] = [:]
        var times: [Duration] = []
        for goal in Self.goals {
            let order = Order(goal.words, front: front, apps: apps, skills: SkillBook(SkillBook.builtIn))
            let start = ContinuousClock.now
            let plan = await commander.plan(order)
            times.append(start.duration(to: .now))
            let steps: [CapabilityCall]? = if case let .steps(calls) = plan { calls } else { nil }
            let verdict = steps == nil ? goal.plan == nil ? "right" : "no plan"
                : goal.plan == steps
                ? "right" : "different"
            table[verdict, default: 0] += 1
            print("GOAL", verdict, "|", goal.words, "|", steps?.map(\.title).joined(separator: ", ") ?? "-")
        }
        print("GOALS", table.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        print("GOALS median", times.sorted()[times.count / 2], "slowest", times.max() ?? .zero)
    }
}
