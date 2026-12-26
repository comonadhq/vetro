import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader

@Suite("Job Tracker Tests")
struct JobTrackerTests {
    @Test("A job ends when its progress went away for 3 looks [control:job-finished]")
    func jobEndsAfterItsProgress() throws {
        var tracker = try tracker()
        tracker.take(.running(title: "A", .percent(80)))
        for look in [JobProgress.notShown, .percent(100), .percent(90), .notShown, .notShown] {
            tracker.take(.running(title: "A", look))
            #expect(!tracker.isOver)
        }
        #expect(tracker.state?.phase == .running(.percent(90)))
        tracker.take(.running(title: "A", .notShown))
        #expect(tracker.state?.phase == .ended(.finished))
        tracker.take(.running(title: "A", .percent(1)))
        #expect(tracker.state?.phase == .ended(.finished))
    }

    @Test("A window with no progress never ends by itself, and a slow look changes nothing [control:job-not-finished]")
    func windowWithNoProgressGoesOn() throws {
        var tracker = try tracker()
        for _ in 0 ..< 9 {
            tracker.take(.running(title: "A", .notShown))
        }
        #expect(tracker.state?.phase == .running(.notShown))
        tracker.take(.running(title: "A", .percent(10)))
        for look in [JobLook.running(title: "A", nil), .notResponding, .running(title: "A", nil), .notResponding] {
            tracker.take(look)
        }
        #expect(tracker.state?.phase == .running(.percent(10)))
    }

    @Test("A job with a question after its progress does not end by itself [control:job-question-resets]")
    func questionAfterTheProgress() throws {
        var tracker = try tracker()
        tracker.take(.running(title: "A", .percent(45)))
        tracker.take(.asks(title: "A", look("The disk is full")))
        for _ in 0 ..< 5 {
            tracker.take(.running(title: "A", .notShown))
        }
        #expect(tracker.state?.phase == .running(.notShown))
    }

    @Test("A window on another Space loses only what the Mac cannot see there [control:job-not-visible]")
    func windowThatIsNotVisible() throws {
        for isInAnotherWindow in [true, false] {
            var tracker = try tracker()
            tracker.take(.running(title: "A", .percent(45), isInAnotherWindow: isInAnotherWindow))
            for _ in 0 ..< 5 {
                tracker.take(.notVisible(title: "A", .notShown))
            }
            #expect(tracker.isOver == !isInAnotherWindow)
            #expect((tracker.state?.phase == .running(.percent(45))) == isInAnotherWindow)
        }
        for (role, staysOpen) in [("AXWindow", true), ("AXSheet", true), ("AXSheet", false)] {
            var tracker = try tracker()
            let question = look("Replace the file?", role: role)
            tracker.take(.asks(title: "A", question, isInAnotherWindow: staysOpen))
            let id = try #require(dialogID(tracker))
            #expect(tracker.take(.notVisible(title: "A", .notShown)) == !staysOpen)
            #expect((dialogID(tracker) == id) == staysOpen)
        }
    }

    @Test("A slow first look still gives the phone a state, and the name has no hidden mark [control:job-first-state]")
    func slowFirstLookGivesAState() throws {
        var tracker = try tracker(name: "\u{200E}Film")
        tracker.take(.notResponding)
        #expect(tracker.state?.phase == .running(.notShown))
        #expect(tracker.state?.app == "Film")
    }

    @Test("A question with a countdown gives 2 alerts at most, and then only Open [control:job-countdown]")
    func countdownKeepsItsNumber() throws {
        let app = FakeJobWindows([.window("A", [.text("30 seconds"), .button("Cancel")])])
        var tracker = try tracker()
        var ids: Set<UUID> = []
        for seconds in 25 ... 30 {
            app.edit("AXStaticText") { $0.text = "\(seconds) seconds" }
            tracker.take(.asks(title: "A", look(in: app)))
            try ids.insert(#require(dialogID(tracker)))
        }
        #expect(ids.count == 2)
        #expect(openOnly(tracker) == .keepsChanging)
        let last = try #require(dialogID(tracker))
        #expect(tracker.asks(last) && tracker.shownQuestion(last) == nil)
        for _ in 0 ..< 3 {
            tracker.take(.asks(title: "A", look(in: app)))
        }
        #expect(dialogID(tracker) != last)
        #expect(openOnly(tracker) == nil)

        let other = FakeJobWindows([.window("A", [.text("30 seconds"), .button("Cancel"), .button("Restart")])])
        tracker.take(.asks(title: "A", look(in: other)))
        #expect(try !ids.contains(#require(dialogID(tracker))))
        #expect(openOnly(tracker) == nil)
    }

    @Test("One dialog keeps one number, and a changed dialog gets a new one [control:job-one-dialog]")
    func dialogKeepsItsNumber() throws {
        var tracker = try tracker()
        let first = look("Replace the file?")
        tracker.take(.asks(title: "A", first))
        let id = try #require(dialogID(tracker))
        tracker.take(.asks(title: "A", first))
        #expect(dialogID(tracker) == id)
        #expect(tracker.asks(id) && tracker.shownQuestion(id) == first)

        tracker.take(.asks(title: "A", look("Erase the disk?")))
        #expect(dialogID(tracker) != id)
        #expect(!tracker.asks(id) && tracker.shownQuestion(id) == nil)

        tracker.take(.running(title: "A", .working))
        tracker.take(.asks(title: "A", first))
        #expect(dialogID(tracker) != id)
    }

    @Test("A blocked Mac sends no title and no text [control:job-no-names]")
    func blockedMacSendsNoNames() throws {
        var tracker = try tracker()
        tracker.take(.asks(title: "Secret plan", look("Delete Secret plan?")))

        let state = try #require(tracker.state?.withoutNames)
        #expect(state.title.isEmpty)
        guard case let .asks(dialog) = state.phase else {
            Issue.record("The question went away")
            return
        }
        #expect(dialog.id == dialogID(tracker))
        #expect(dialog.title.isEmpty && dialog.message.isEmpty)
        #expect(dialog.choices == .openOnly(.notShown))
    }

    private func tracker(name: String = "Film") throws -> JobTracker {
        try JobTracker(id: UUID(), app: MenuApp(bundleID: FrontmostAppBundleID("com.example.film"), name: name))
    }

    private func openOnly(_ tracker: JobTracker) -> DialogOpenReason? {
        guard case let .asks(dialog) = tracker.state?.phase, case let .openOnly(reason) = dialog.choices else {
            return nil
        }
        return reason
    }

    private func dialogID(_ tracker: JobTracker) -> UUID? {
        if case let .asks(dialog) = tracker.state?.phase { dialog.id } else { nil }
    }

    @Test("A slow countdown gives 2 alerts at most too [control:job-slow-countdown]")
    func slowCountdownKeepsItsNumber() throws {
        let app = FakeJobWindows([.window("A", [.text(""), .button("Cancel")])])
        var tracker = try tracker()
        var ids: Set<UUID> = []
        for seconds in 25 ... 30 {
            app.edit("AXStaticText") { $0.text = "\(seconds) seconds" }
            for _ in 0 ..< 2 {
                tracker.take(.asks(title: "A", look(in: app)))
                try ids.insert(#require(dialogID(tracker)))
            }
        }
        #expect(ids.count == 2)
        #expect(openOnly(tracker) == .keepsChanging)
    }

    private func look(_ title: String, role: String = "AXWindow") -> DialogLook {
        look(in: FakeJobWindows([FakePart(role: role, title: title, parts: [.text(title), .button("OK")])]))
    }

    private func look(in fake: FakeJobWindows) -> DialogLook {
        let parts = fake.state.withLock { state in state.windows.compactMap { state.parts[$0] } }
        let inside = parts[0].children.compactMap { element in fake.state.withLock { $0.parts[element] } }
        return WindowRules.dialog(parts[0], parts: inside, isProtected: false)
    }
}
