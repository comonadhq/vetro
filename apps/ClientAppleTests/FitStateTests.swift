import CoreProtocol
import Testing
@testable import VetroClient

@Suite("The steps of Fit to iPhone")
struct FitStateTests {
    private static let notes = WindowKey(windowID: 11, ownerPID: 400)
    private static let mail = WindowKey(windowID: 12, ownerPID: 400)
    private static let split = ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true)
    private static let person = FitPlan(
        start: .person,
        earlierSetup: split,
        earlierDisplayID: 2,
        roomierSizes: [.standard, .moreSpace]
    )
    private static let saved = FitPlan(start: .savedChoice, earlierDisplayID: 1)
    private static let personWithNoDisplay = FitPlan(start: .person, earlierSetup: split, hasMacDisplay: false)
    private static let savedWithNoDisplay = FitPlan(start: .savedChoice, hasMacDisplay: false)
    private static let tooLarge = ClientWindowsState.Problem.refused(.tooLarge, app: "Xcode")
    private static let cannotMove = ClientWindowsState.Problem.refused(.cannotMove, app: "Mail")

    private struct Path: Equatable {
        var state: FitState
        var effects: [[FitEffect]] = []
    }

    private static func run(_ events: [FitEvent], from start: FitState = .idle) -> Path {
        events.reduce(into: Path(state: start)) { path, event in
            let next = path.state.step(event)
            path = Path(state: next.state, effects: path.effects + [next.effects])
        }
    }

    @Test("One tap of a person leaves Split, makes the display and brings the front window [control:fit-steps]")
    func pathOfAPerson() {
        let path = Self.run([
            .start(Self.person), .listed([Self.notes, Self.mail]), .displayShown, .listed([Self.mail, Self.notes]),
            .arranged
        ])
        #expect(path.state == .fitted(Self.person))
        #expect(path.effects == [
            [.askForWindows], [.showWholePicture, .askForDisplay(nil)], [.askForWindows], [.arrange(Self.notes)],
            [.saveView]
        ])
        #expect(Self.run([.undo], from: path.state) == Path(
            state: .goingBack(Self.person, because: nil),
            effects: [[.restoreView(Self.person), .endDisplay(keepsChoice: false)]]
        ))
    }

    @Test("A saved choice takes the same way, changes no view and says nothing [control:fit-steps-saved]")
    func pathOfASavedChoice() {
        let path = Self.run([
            .start(Self.saved), .listed([Self.notes]), .displayShown, .listed([Self.mail]), .arranged
        ])
        #expect(path == Path(
            state: .idle,
            effects: [[.askForWindows], [.askForDisplay(nil)], [.askForWindows], [.arrange(Self.mail)], []]
        ))
        for event in [FitEvent.listed([]), .listFailed(.arrangementNoAnswer)] {
            #expect(Self.run([.start(Self.saved), event]) == Path(state: .idle, effects: [[.askForWindows], []]))
        }
    }

    @Test("Without a window or an answer, no display comes, and a person gets the reason [control:fit-steps-none]")
    func noWindowMakesNoDisplay() {
        let problems: [(FitEvent, ClientWindowsState.Problem)] = [
            (.listed([]), .noWindow),
            (.listFailed(.arrangementNoAnswer), .arrangementNoAnswer),
            (.listFailed(.blocked(.screenLocked)), .blocked(.screenLocked))
        ]
        for (event, problem) in problems {
            let path = Self.run([.start(Self.person), event])
            #expect(path == Path(state: .idle, effects: [[.askForWindows], [.tell(problem)]]))
        }
    }

    @Test("A Mac with no display gets one with no window, and it stays [control:fit-steps-no-display]")
    func macWithNoDisplayNeedsNoWindow() {
        let empty: [FitEvent] = [.listed([]), .displayShown, .listed([])]
        #expect(Self.run([.start(Self.personWithNoDisplay)] + empty) == Path(
            state: .fitted(Self.personWithNoDisplay),
            effects: [
                [.askForWindows], [.showWholePicture, .askForDisplay(nil)], [.askForWindows], [.saveView, .closeSheet]
            ]
        ))
        #expect(Self.run([.start(Self.savedWithNoDisplay)] + empty) == Path(
            state: .idle,
            effects: [[.askForWindows], [.askForDisplay(nil)], [.askForWindows], []]
        ))
        let late = Self.run([
            .start(Self.savedWithNoDisplay), .listed([]), .displayShown, .listed([Self.mail]), .arranged
        ])
        #expect(late.effects.suffix(2) == [[.arrange(Self.mail)], []])
    }

    @Test("A Mac with no display keeps the new one when its window does not come [control:fit-keeps-only-display]")
    func macWithNoDisplayKeepsTheNewOne() {
        let refused = Self.run(
            [.refused(Self.cannotMove)],
            from: .bringingWindow(Self.personWithNoDisplay, window: Self.notes)
        )
        #expect(refused == Path(
            state: .fitted(Self.personWithNoDisplay),
            effects: [[.saveView, .tell(Self.cannotMove)]]
        ))
        for plan in [Self.personWithNoDisplay, Self.savedWithNoDisplay] {
            for state in Self.states(of: plan) {
                for event in Self.events(with: plan) where event != .undo && event != .locked {
                    let ends = state.step(event).effects.contains { if case .endDisplay = $0 { true } else { false } }
                    #expect(!ends, "\(state) \(event)")
                }
            }
        }
    }

    @Test("A Mac that lost its own display keeps the new one after a failure [control:fit-monitor-gone]")
    func macThatLostItsDisplayKeepsTheNewOne() {
        for plan in [Self.person, Self.saved] {
            let bringing = FitState.bringingWindow(plan, window: Self.notes)
            let ends: [FitEvent] = [
                .refused(Self.cannotMove), .refused(.windowGone), .listFailed(.arrangementNoAnswer), .listed([])
            ]
            for event in ends {
                let kept = bringing.step(event, hasMacDisplay: false)
                #expect(!kept.state.isWorking, "\(event)")
                #expect(!kept.effects.contains(.endDisplay(keepsChoice: plan == Self.saved)), "\(event)")
                let back = bringing.step(event, hasMacDisplay: true)
                #expect(back.effects.contains(.endDisplay(keepsChoice: plan == Self.saved)), "\(event)")
            }
        }
    }

    @Test("A refused window ends the display, then the old display and the reason show [control:fit-steps-back]")
    func refusedWindowGoesBack() {
        let bringing = FitState.bringingWindow(Self.person, window: Self.notes)
        let ends: [(FitEvent, ClientWindowsState.Problem?)] = [
            (.refused(Self.cannotMove), Self.cannotMove),
            (.listFailed(.arrangementNoAnswer), .arrangementNoAnswer),
            (.listed([]), .noWindow),
            (.locked, nil)
        ]
        for (event, problem) in ends {
            let reason = problem.map { [FitEffect.tell($0)] } ?? []
            #expect(Self.run([event, .displayMissing], from: bringing) == Path(state: .idle, effects: [
                [.restoreView(Self.person), .endDisplay(keepsChoice: false)],
                [.showEarlierDisplay(Self.person)] + reason
            ]))
        }
        let savedEnd = Self.run([.refused(Self.cannotMove)], from: .bringingWindow(Self.saved, window: Self.notes))
        #expect(savedEnd.effects == [[.restoreView(Self.saved), .endDisplay(keepsChoice: true)]])
    }

    @Test("Another picture gives back the view in each step that changed it [control:fit-leave-view]")
    func otherPictureGivesBackTheView() {
        for state in Self.states(of: Self.person) where state.planWithTemporaryView != nil {
            for event in [FitEvent.otherPicture, .displayMissing] {
                let path = Self.run([event], from: state)
                #expect(path == Path(state: .idle, effects: [[.restoreView(Self.person)]]), "\(state) \(event)")
            }
        }
    }

    @Test("A window that is too large asks for each larger display one time [control:fit-larger-display]")
    func largeWindowGetsALargerDisplay() {
        let round: [FitEvent] = [.displayShown, .listed([Self.notes]), .refused(Self.tooLarge)]
        let path = Self.run([.start(Self.person), .listed([Self.notes])] + round + round + round)
        let displays = path.effects.joined().filter { if case .askForDisplay = $0 { true } else { false } }
        #expect(displays == [.askForDisplay(nil), .askForDisplay(.standard), .askForDisplay(.moreSpace)])
        var last = Self.person
        last.roomierSizes = []
        #expect(path.state == .goingBack(last, because: Self.tooLarge))
    }

    @Test("Each state gives one step for each event, and only a listed pair changes it [control:fit-total]")
    func eachPairHasOneStep() {
        let moves: [String: Set<String>] = [
            "idle": ["start"],
            "findingWindow": ["listed", "listFailed", "otherPicture", "locked"],
            "makingDisplay": ["displayShown", "displayMissing", "otherPicture", "locked"],
            "bringingWindow": [
                "listed", "displayShown", "arranged", "refused", "listFailed", "locked", "displayMissing",
                "otherPicture"
            ],
            "fitted": ["undo", "messageEnded", "otherPicture", "displayMissing", "locked"],
            "goingBack": ["displayMissing", "displayShown", "otherPicture"]
        ]
        for plan in [Self.person, Self.saved, Self.personWithNoDisplay, Self.savedWithNoDisplay] {
            for state in Self.states(of: plan) {
                for event in Self.events(with: plan) {
                    let next = state.step(event)
                    let isListed = moves[Self.name(of: state)]?.contains(Self.name(of: event)) == true
                    let hasMoved = next.state != state || !next.effects.isEmpty
                    #expect(hasMoved == isListed, "\(state) \(event)")
                }
            }
        }
    }

    @Test("In each order of the events, no empty display stays on the screen [control:fit-never-empty]")
    func noEmptyDisplayStays() {
        for plan in [Self.person, Self.saved] {
            var known: [FitWorld] = [FitWorld(plan: plan)]
            var next = 0
            while next < known.count {
                let world = known[next]
                next += 1
                #expect(!world.showsEmptyDisplayAtRest, "\(world)")
                for later in world.nextWorlds where !known.contains(later) {
                    known.append(later)
                }
            }
            #expect(known.count > 20, "The search saw only \(known.count) worlds")
            #expect(known.contains { !$0.state.isWorking && $0.mac == .fitted })
        }
    }

    private static func states(of plan: FitPlan) -> [FitState] {
        [
            .idle, .findingWindow(plan), .makingDisplay(plan, window: notes), .bringingWindow(plan, window: notes),
            .fitted(plan), .goingBack(plan, because: nil), .goingBack(plan, because: cannotMove)
        ]
    }

    private static func events(with plan: FitPlan) -> [FitEvent] {
        [
            .start(plan), .listed([]), .listed([notes]), .listed([mail]), .listFailed(.arrangementNoAnswer),
            .displayShown, .displayMissing, .arranged, .refused(tooLarge), .refused(cannotMove), .undo, .messageEnded,
            .otherPicture, .locked
        ]
    }

    private static func name(of value: some Any) -> String {
        String("\(value)".prefix { $0 != "(" })
    }
}

private struct FitWorld: Equatable {
    enum Mac: Equatable {
        case own
        case empty
        case fitted
    }

    let plan: FitPlan
    var state = FitState.idle
    var mac = Mac.own
    var isDisplayAsked = false
    var isEndAsked = false
    var isListAsked = false
    var isMoveAsked = false
    var hasPersonLeft = false

    var showsEmptyDisplayAtRest: Bool {
        !state.isWorking && mac == .empty && !hasPersonLeft && !isEndAsked
    }

    var nextWorlds: [FitWorld] {
        var worlds: [FitWorld] = []
        func add(_ event: FitEvent, _ change: (inout FitWorld) -> Void = { _ in }) {
            var next = self
            change(&next)
            next.take(event)
            worlds.append(next)
        }
        if state == .idle, mac == .own, !hasPersonLeft {
            add(.start(plan))
        }
        if isListAsked {
            for windows in [[], [WindowKey(windowID: 11, ownerPID: 400)]] {
                add(.listed(windows)) { $0.isListAsked = false }
            }
            add(.listFailed(.arrangementNoAnswer)) { $0.isListAsked = false }
        }
        if isDisplayAsked {
            add(.displayShown) { ($0.isDisplayAsked, $0.mac) = (false, $0.mac == .own ? .empty : $0.mac) }
            add(mac == .own ? .displayMissing : .displayShown) { $0.isDisplayAsked = false }
        }
        if isMoveAsked, !isEndAsked {
            add(.arranged) { ($0.isMoveAsked, $0.mac) = (false, .fitted) }
            for refusal in [WindowRefusal.tooLarge, .cannotMove] {
                add(.refused(.refused(refusal, app: ""))) { $0.isMoveAsked = false }
            }
        }
        if isEndAsked {
            add(.displayMissing) { ($0.isEndAsked, $0.mac) = (false, .own) }
        }
        if mac != .own, !isDisplayAsked, !isEndAsked {
            add(.displayMissing) { ($0.isMoveAsked, $0.mac) = (false, .own) }
        }
        add(.otherPicture) { $0.hasPersonLeft = true }
        add(.locked)
        add(.undo)
        add(.messageEnded)
        return worlds
    }

    private mutating func take(_ event: FitEvent) {
        let next = state.step(event)
        state = next.state
        for effect in next.effects {
            switch effect {
            case .askForWindows: isListAsked = true
            case .askForDisplay: isDisplayAsked = true
            case .arrange: isMoveAsked = true
            case .endDisplay: (isDisplayAsked, isEndAsked, isMoveAsked) = (false, true, false)
            case .showWholePicture, .saveView, .closeSheet, .restoreView, .showEarlierDisplay, .tell: break
            }
        }
    }
}
