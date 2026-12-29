import Commander
import Foundation
import Testing

@Suite("Deictic grounding, named targets and guide requests")
struct GroundingAndTargetsTests {
    @Test("Deictic cue detector recognizes this, these, here and excludes dictation [prop:voice-live-grounding]")
    func deicticCueDetection() {
        #expect(DeicticCue.detect(in: "click this") == .thisItem)
        #expect(DeicticCue.detect(in: "Now please click this button") == .thisItem)
        #expect(DeicticCue.detect(in: "move these files to Desktop") == .theseItems)
        #expect(DeicticCue.detect(in: "scroll down here") == .here)
        #expect(DeicticCue.detect(in: "open that one") == .thatOne)
        #expect(DeicticCue.detect(in: "type this is a test") == nil)
        #expect(DeicticCue.detect(in: "Now dictate here is my note") == nil)
        #expect(DeicticCue.detect(in: "search \"this item\"") == nil)
        #expect(DeicticCue.detect(in: "open Notes") == nil)
    }

    @Test("Grounding snapshot formats live subtitle and verifies focus drift")
    func groundingSnapshotSubtitleAndFocusCheck() {
        let now = ContinuousClock.now
        let snap = GroundingSnapshot(
            cue: .thisItem,
            appName: "Notes",
            bundleID: "com.apple.Notes",
            windowTitle: "Draft",
            point: GroundingPoint(x: 120, y: 240),
            controlName: "Preview",
            source: .hostPointer,
            capturedAt: now
        )
        #expect(snap.subtitle == "“this” → Preview in Notes")
        #expect(snap.matches(bundleID: "com.apple.Notes", windowTitle: "Draft"))
        #expect(!snap.matches(bundleID: "com.apple.Safari", windowTitle: "Draft"))
        #expect(!snap.matches(bundleID: "com.apple.Notes", windowTitle: "Other"))

        let touch = GroundingAnchorPicker.pick(
            hostPointer: GroundingPoint(x: 10, y: 20),
            hostMovedAt: now - .seconds(3),
            clientTouch: GroundingPoint(x: 300, y: 400),
            clientTouchedAt: now - .seconds(1),
            now: now
        )
        #expect(touch == .init(point: GroundingPoint(x: 300, y: 400), source: .clientTouch))

        let localNewer = GroundingAnchorPicker.pick(
            hostPointer: GroundingPoint(x: 10, y: 20),
            hostMovedAt: now,
            clientTouch: GroundingPoint(x: 300, y: 400),
            clientTouchedAt: now - .seconds(1),
            now: now
        )
        #expect(localNewer == .init(point: GroundingPoint(x: 10, y: 20), source: .hostPointer))

        let expiredTouch = GroundingAnchorPicker.pick(
            hostPointer: GroundingPoint(x: 10, y: 20),
            hostMovedAt: now - .seconds(10),
            clientTouch: GroundingPoint(x: 300, y: 400),
            clientTouchedAt: now - .seconds(6),
            now: now
        )
        #expect(expiredTouch == .init(point: GroundingPoint(x: 10, y: 20), source: .hostPointer))
    }

    @Test("Named target resolver asks on ties and blocks protected paths [prop:voice-target-ties]")
    func namedTargetResolutionAndProtectedPaths() {
        let reportQ1 = NamedTargetCandidate(
            id: "1",
            title: "Report Q1.pdf",
            subtitle: "Documents",
            path: "/Users/a/Documents/Report Q1.pdf",
            kind: .spotlightFile
        )
        let reportQ2 = NamedTargetCandidate(
            id: "2",
            title: "Report Q2.pdf",
            subtitle: "Documents",
            path: "/Users/a/Documents/Report Q2.pdf",
            kind: .spotlightFile
        )
        let secret = NamedTargetCandidate(
            id: "3", title: "id_rsa", subtitle: ".ssh", path: "/Users/a/.ssh/id_rsa", kind: .spotlightFile
        )
        let env = NamedTargetCandidate(
            id: "4", title: ".env", subtitle: "project", path: "/Users/a/Documents/.env", kind: .spotlightFile
        )

        #expect(NamedTargetResolver.resolve(query: "Report Q1", candidates: [reportQ1, reportQ2]) == .unique(reportQ1))
        #expect(
            NamedTargetResolver.resolve(query: "Report", candidates: [reportQ1, reportQ2])
                == .ambiguous([reportQ1, reportQ2])
        )
        #expect(
            NamedTargetResolver.resolve(query: "Report Q1", candidates: [reportQ1], isComplete: false)
                == .incomplete([reportQ1])
        )
        #expect(
            NamedTargetResolver.resolve(query: "Missing", candidates: [reportQ1], isComplete: false) == .incomplete([])
        )
        #expect(NamedTargetResolver.resolve(query: "💡", candidates: [reportQ1], isComplete: false) == .incomplete([]))
        #expect(NamedTargetResolver.resolve(query: "💡", candidates: [reportQ1], isComplete: true) == .none)
        #expect(
            NamedTargetResolver.disambiguate("Report Q1", among: [reportQ1], isComplete: false)
                == .incomplete([reportQ1])
        )
        #expect(NamedTargetResolver.resolve(query: "id_rsa", candidates: [secret]) == .none)
        #expect(NamedTargetResolver.resolve(query: ".env", candidates: [env]) == .none)

        let docsBudget = NamedTargetCandidate(
            id: "/Users/a/Documents/Budget.pdf",
            title: "Budget.pdf",
            subtitle: "Documents",
            path: "/Users/a/Documents/Budget.pdf",
            kind: .spotlightFile
        )
        let dlBudget = NamedTargetCandidate(
            id: "/Users/a/Downloads/Budget.pdf",
            title: "Budget.pdf",
            subtitle: "Downloads",
            path: "/Users/a/Downloads/Budget.pdf",
            kind: .spotlightFile
        )
        #expect(NamedTargetResolver.disambiguate("in Downloads", among: [docsBudget, dlBudget]) == .unique(dlBudget))
        #expect(NamedTargetResolver.disambiguate("Documents", among: [docsBudget, dlBudget]) == .unique(docsBudget))
    }

    @Test("Guide request parser extracts multi-step sequences and ignores dictation")
    func guideRequestParsing() {
        #expect(GuideRequest.parse("Show me how to click Format then click Bold") == "click Format then click Bold")
        #expect(GuideRequest.parse("Please guide me through open Settings") == "open Settings")
        #expect(GuideRequest.parse("type show me how to click Format") == nil)
        #expect(GuideRequest.parse("click Format") == nil)
    }
}
