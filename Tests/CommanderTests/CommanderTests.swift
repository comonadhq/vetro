import Testing
@testable import Commander

private let apps = AppNames(["Notes", "Calendar", "Safari", "Mail"])
private let letter = FrontPlace(name: "Letter", bundleID: "com.example.letter")

private func order(_ goal: String, front: FrontPlace = letter, controls: [String] = []) -> Order {
    Order(goal, front: front, apps: apps, skills: SkillBook(SkillBook.builtIn), controls: controls)
}

private func plan(_ order: Order, _ answers: [String]...) async -> CommandPlan {
    let left = Answers(answers)
    return await ModelCommander { _, _ in await left.next() }.plan(order)
}

private actor Answers {
    private var answers: [[String]]
    init(_ answers: [[String]]) { self.answers = answers }
    func next() -> [String] { answers.count > 1 ? answers.removeFirst() : answers.first ?? [] }
}

@Suite("Planning with a model")
struct CommanderTests {
    @Test("The model chooses only from the options and both answers must agree")
    func agreement() async {
        let request = order("I want my calendar next to my notes")
        let answer = ["Put Calendar on the left half", "Put Notes on the right half"]
        #expect(await plan(request, answer).calls == [
            .openApp("Calendar"), .place(WindowSpot(.left)), .openApp("Notes"), .place(WindowSpot(.right))
        ])
        #expect(await plan(request, answer, ["Put Notes on the left half"]) == .noPlan)
        #expect(await plan(request, ["Delete everything"]) == .noPlan)
        #expect(await plan(request, []) == .noPlan)
        #expect(await plan(request, answer + [answer[0]]) == .noPlan)
    }

    @Test("A plan that forgets an app or places one window twice is no plan")
    func coverage() async {
        let request = order("I want my calendar next to my notes")
        #expect(await plan(request, ["Put Calendar on the left half"]) == .noPlan)
        #expect(await plan(request, [
            "Put Calendar on the left half", "Put Calendar on the right half", "Open Notes"
        ]) == .noPlan)
    }

    @Test("A goal that sends, deletes or writes never reaches the model", arguments: [
        "delete my notes", "send the mail to Sam", "buy the ticket in Safari", "type hello in Notes",
        "log in to Mail", "do not open Notes", "open “Notes”"
    ])
    func refused(_ goal: String) async {
        #expect(await plan(order(goal), ["Open Notes"]) == .refused)
    }

    @Test("Rules arrange named apps with no model", arguments: [
        ("I want my calendar next to my notes", ["Open Calendar", "left", "Open Notes", "right"]),
        ("Notes at the left and Safari at the right please", ["Open Notes", "left", "Open Safari", "right"]),
        ("put mail and calendar side by side", ["Open Mail", "left", "Open Calendar", "right"]),
        ("let me see mail over the whole screen", ["Open Mail", "fills"]),
        ("get me to my notes", ["Open Notes"]), ("I need to look at Safari now", ["Open Safari"]),
        ("notes on the left and mail on the left", []), ("Safari and dark mode", []), ("notes next to nothing", []),
        ("delete my notes", []), ("open the page in Safari", [])
    ] as [(String, [String])])
    func rules(_ goal: String, _ expected: [String]) async {
        let plan = await RuleCommander().plan(order(goal))
        let titles: [String] = plan.calls?.map(\.title) ?? []
        #expect(titles.count == expected.count && zip(titles, expected).allSatisfy { $0.contains($1) }, "\(titles)")
    }

    @Test("The options come from the words, the skills and the controls in view")
    func options() {
        let titles = order("show my week in calendar", controls: ["Next Page"]).options.map(\.title)
        #expect(titles.contains("Open Calendar") && titles.contains("Calendar: Show this week"))
        #expect(titles.contains("Next Page") && !titles.contains("Open Notes"))
        #expect(titles.count <= Order.mostOptions)
        #expect(!titles.contains("Notes: Write a note"))
    }

    @Test("Two typing steps stay two steps, and only a whole phrase uses the last field [control:desktop-talk-split]")
    func fieldPhrase() {
        #expect(FollowUp.usesLastField("Type Sam in it."))
        #expect(!FollowUp.usesLastField("Type “Sam” into Search; type “Alex” in it"))
        #expect(!FollowUp.usesLastField("Type Sam into Search; type Alex in it"))
    }

    @Test("A skill step of the front app cannot follow a switch to another app [control:desktop-skill-plan-app]")
    func strandedSkillStep() async {
        let preview = FrontPlace(name: "Preview", bundleID: "com.apple.Preview")
        let request = order("the next picture and then my notes", front: preview)
        #expect(await plan(request, ["Open Notes", "Preview: Next page or picture"]) == .noPlan)
        #expect(await plan(request, ["Preview: Next page or picture", "Open Notes"]) != .noPlan)
    }

    @Test("An app that is already open is not opened twice")
    func joined() async {
        let request = order("open calendar and show my week in it")
        #expect(await plan(request, ["Open Calendar", "Calendar: Show this week"]).calls == [
            .openApp("Calendar"),
            .press("Week")
        ])
    }
}
