import AppKit
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test(
        "With Destructive steps only, each step from a phone waits for a hand on the Mac [control:phone-hand]",
        arguments: ["Next Page", "Next Page then Next Page then type “tea” into Search", "Open Notes"]
    )
    func phoneWordsWait(request: String) async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages(withSearch: true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: request, on: mac)
        for consent in ["yes", "do it", "go on"] {
            await desktop.take(utterance: consent, on: mac)
        }
        await desktop.proceed(on: mac)
        #expect(!desktop.runsUnasked(on: mac))
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed }.isEmpty, "\(desktop.phase)")
    }

    @Test("The hand lock holds for the rest of a request, also after the phone left [control:phone-hand-rest]")
    func lockOutlivesThePhone() async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: "Next Page then Next Page then Next Page", on: mac)
        desktop.talk.leavePhone()
        #expect(windows.pressed.isEmpty)
        await desktop.approveShown(on: mac)
        #expect(windows.pressed == ["Next Page"])
        await desktop.next(on: mac)
        await desktop.proceed(on: mac)
        #expect(windows.pressed == ["Next Page"] && desktop.awaitsApproval, "\(desktop.phase)")
    }

    @Test("A new request of the hand or of the Mac microphone ends the lock [control:phone-hand-new]", arguments: [
        true, false
    ])
    func newRequestEndsTheLock(isTyped: Bool) async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages(withSearch: true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: "Next Page", on: mac)
        desktop.talk.leavePhone()
        desktop.reset()
        if isTyped {
            desktop.words = "Search"
            await desktop.find(on: mac, trusted: true)
            #expect(desktop.isBusy && desktop.runsUnasked(on: mac), "\(desktop.phase)")
        } else {
            await desktop.take(utterance: "Next Page", on: mac)
            #expect(windows.pressed == ["Next Page"], "\(desktop.phase)")
        }
    }

    @Test(
        "A typed request runs as before, and the next words of the phone wait [control:phone-hand-mix]"
    )
    func phoneWordsLockAgain() async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.hearPhone("Sam’s iPhone")
        desktop.words = "Next Page"
        await desktop.find(on: mac, trusted: true)
        #expect(windows.pressed == ["Next Page"])
        await desktop.take(utterance: "Next Page", on: mac)
        #expect(windows.pressed == ["Next Page"], "\(desktop.phase)")
    }

    @Test("Words of a phone stay locked in the field until the hand replaces them [control:phone-hand-edit]")
    func wordsStayLockedInTheField() async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages(withSearch: true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: "Next Page then Next Page", on: mac)
        desktop.talk.leavePhone()
        desktop.revise(on: mac)
        #expect(desktop.phase == .idle && desktop.words.contains("Next Page"), "\(desktop.phase)")
        await desktop.find(on: mac, trusted: true)
        #expect(windows.pressed.isEmpty && desktop.awaitsApproval, "\(desktop.phase)")

        desktop.revise(on: mac)
        desktop.replaceWords("Search")
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.isBusy && desktop.runsUnasked(on: mac), "\(desktop.phase)")
    }

    enum NewPlace: CaseIterable { case replacement, clearedBar, intent }

    @Test(
        "A new request with the words of a phone keeps the lock, and other words run [control:phone-hand-paste]",
        arguments: NewPlace.allCases
    )
    func pastedWordsKeepTheLock(place: NewPlace) async throws {
        let (mac, desktop) = try await changedPhoneRequest("Next Page")
        defer { endRequest(of: desktop) }
        await desktop.find(on: mac, trusted: true)
        for (words, isFree) in [("Next Page", false), ("Search", true)] {
            switch place {
            case .replacement:
                desktop.beginReplacement(on: mac)
                desktop.replacement = words
                await desktop.startReplacement(on: mac, trusted: true)
            case .clearedBar:
                desktop.reset()
                desktop.words = words
                await desktop.find(on: mac, trusted: true)
            case .intent:
                desktop.reset()
                desktop.replaceWords(words)
                await desktop.find(on: mac, trusted: true)
            }
            #expect(desktop.isBusy && desktop.runsUnasked(on: mac) == isFree, "\(words) \(desktop.phase)")
        }
        #expect(windows.pressed.isEmpty)
    }

    @Test("Return before Vetro reads the words of a phone keeps the lock [control:phone-hand-early]")
    func earlyReturnKeepsTheLock() async throws {
        let mac = try makeFreeMac()
        turnsPages()
        let desktop = mac.ask.services.desktop
        defer { endRequest(of: desktop) }
        let (names, arrive) = AsyncStream.makeStream(of: [String].self)
        desktop.talk.namesReadAt = nil
        desktop.talk.catalog = { await names.first { _ in true } ?? [] }
        desktop.talk.hearPhone("Sam’s iPhone")
        let spoken = Task { await desktop.take(utterance: "Next Page", on: mac) }
        try await waitUntil { desktop.words == "Next Page" }
        await desktop.find(on: mac, trusted: true)
        arrive.finish()
        await spoken.value
        #expect(windows.pressed.isEmpty && desktop.awaitsApproval, "\(desktop.phase)")
        #expect(!desktop.runsUnasked(on: mac))
    }

    @Test("Vetro knows each word of a phone for 5 minutes after its last use [control:phone-hand-memory]")
    func memoryOfThePhone() {
        let start = ContinuousClock.now
        let (later, end) = (start + .seconds(60), start + PhoneMemory.longest)
        #expect(PhoneMemory.longest == .seconds(300))
        var memory = PhoneMemory()
        #expect(!memory.isPart(of: "Open Notes", at: start) && !memory.isPart(of: "", at: start))
        memory.hear(PhoneDraft.words(in: "Open Résumé and Notes"), at: start)
        let once = memory
        memory.hear(PhoneDraft.words(in: "notes, OPEN resume"), at: start)
        #expect(memory == once)
        for words in ["open Calendar", "Search then resume", "NOTES"] {
            #expect(memory.isPart(of: words, at: later), "\(words)")
        }
        #expect(!memory.isPart(of: "Search and then Preview", at: later))
        memory.hear(["notes"], at: later)
        #expect(memory.isPart(of: "Notes", at: end) && !memory.isPart(of: "Open", at: end))
        #expect(!memory.isPart(of: "Notes", at: later + PhoneMemory.longest))
    }

    @Test(
        "A request that mixes words of a phone with new ones starts their 5 minutes again [control:phone-hand-reused]"
    )
    func reusedWordsStayLocked() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { endRequest(of: desktop) }
        turnsPages(withSearch: true)
        let start = ContinuousClock.now
        desktop.talk.phoneMemory.hear(PhoneDraft.words(in: "Next Page"), at: start - .seconds(240))
        desktop.words = "Next Page then Search"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.awaitsApproval && desktop.remaining.count == 1, "\(desktop.phase)")
        desktop.reset()
        let (memory, later) = (desktop.talk.phoneMemory, start + .seconds(240))
        #expect(memory.isPart(of: "Next", at: later) && memory.isPart(of: "Page", at: later))
        #expect(!memory.isPart(of: "Search", at: later))
    }

    @Test("A step put in front of the words of a phone keeps their lock [control:phone-hand-front]")
    func stepInFrontKeepsTheLock() async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: "Next Page", on: mac)
        desktop.talk.leavePhone()
        desktop.revise(on: mac)
        desktop.words = try #require(DesktopPlan.prepending("Next Page", to: desktop.words))
        await desktop.find(on: mac, trusted: true)
        #expect(windows.pressed.isEmpty && desktop.awaitsApproval, "\(desktop.phase)")
    }

    @Test("A correction on the Mac keeps the lock on the later steps of a phone [control:phone-hand-correct]")
    func correctionKeepsTheLock() async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: "Next Page then Next Page", on: mac)
        desktop.talk.leavePhone()
        desktop.revise(on: mac)
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.awaitsApproval && desktop.remaining.count == 1, "\(desktop.phase)")
        await desktop.take(utterance: "no, Next Page", on: mac)
        #expect(windows.pressed.isEmpty && desktop.awaitsApproval && !desktop.runsUnasked(on: mac), "\(desktop.phase)")
    }

    @Test("Words of a phone start no recording of a skill, also after Change [control:phone-hand-recorder]")
    func changedWordsStartNoRecording() async throws {
        let (mac, desktop) = try await changedPhoneRequest("Next Page then start recording a skill")
        defer {
            desktop.talk.recorder.cancel()
            endRequest(of: desktop)
            mac.ask.services.panel.close()
        }
        desktop.words = "start recording a skill"
        await desktop.find(on: mac, trusted: true)
        #expect(!desktop.talk.recorder.isActive && desktop.phase == .idle)
        #expect(desktop.talk.notice?.text.contains("⌃⌥W") == true)
        desktop.reset()
        desktop.talk.phoneMemory = PhoneMemory()
        desktop.words = "start recording a skill"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.talk.recorder.isRecording)
    }

    @Test("Cut and paste keeps the lock on the words of a phone [control:phone-hand-cut]")
    func cutAndPasteKeepsTheLock() async throws {
        let (mac, desktop) = try await changedPhoneRequest("Next Page then Next Page")
        defer { endRequest(of: desktop) }
        let words = desktop.words
        desktop.words = ""
        desktop.words = "Next Page then " + words
        await desktop.find(on: mac, trusted: true)
        #expect(windows.pressed.isEmpty && desktop.awaitsApproval, "\(desktop.phase)")
    }

    @Test("A second Return before the first one reads the words keeps the lock [control:phone-hand-twice]")
    func twoReturnsKeepTheLock() async throws {
        let (mac, desktop) = try await changedPhoneRequest("Next Page")
        defer { endRequest(of: desktop) }
        desktop.talk.namesReadAt = nil
        desktop.talk.catalog = {
            try? await Task.sleep(for: .milliseconds(80))
            return []
        }
        let returns = (0 ..< 2).map { _ in Task { await desktop.find(on: mac, trusted: true) } }
        for each in returns { await each.value }
        #expect(windows.pressed.isEmpty && desktop.awaitsApproval, "\(desktop.phase)")
        #expect(!desktop.runsUnasked(on: mac))
    }

    @Test("A request typed over the words of a phone is a request of the hand [control:phone-hand-over]")
    func typingOverTheWordsEndsTheLock() async throws {
        let (mac, desktop) = try await changedPhoneRequest("Next Page")
        defer { endRequest(of: desktop) }
        desktop.words = "Search"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.isBusy && desktop.runsUnasked(on: mac), "\(desktop.phase)")
    }

    @Test("A draft that the change of the app dropped locks only its own words [control:phone-hand-dropped]")
    func droppedDraftLocksItsOwnWords() async throws {
        let (mac, desktop) = try await changedPhoneRequest("Next Page")
        defer { endRequest(of: desktop) }
        desktop.cancel()
        #expect(desktop.words.isEmpty)
        desktop.words = "Next Page"
        await desktop.find(on: mac, trusted: true)
        #expect(windows.pressed.isEmpty && desktop.awaitsApproval, "\(desktop.phase)")
        desktop.reset()
        desktop.words = "Search"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.isBusy && desktop.runsUnasked(on: mac), "\(desktop.phase)")
    }

    @Test("Words of a phone that are no request leave a typed request as it was [control:phone-hand-noise]")
    func noiseLeavesTheTypedRequest() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { endRequest(of: desktop) }
        turnsPages(withSearch: true)
        desktop.talk.hearPhone("Sam’s iPhone")
        desktop.words = "Search then Next Page"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.isBusy && desktop.remaining.count == 1, "\(desktop.phase)")
        for noise in ["um", "that looks nice"] {
            await desktop.take(utterance: noise, on: mac)
            #expect(desktop.runsUnasked(on: mac) && desktop.remaining.count == 1, "\(noise)")
        }
        await desktop.take(utterance: "Click Next Page", on: mac)
        #expect(windows.pressed.isEmpty && desktop.awaitsApproval && !desktop.runsUnasked(on: mac))
    }

    @Test("A stop of the phone ends its talk and no request of the hand [control:phone-hand-stop]", arguments: [
        "stop", "cancel it all"
    ])
    func stopOfThePhoneKeepsTheTypedRequest(stop: String) async throws {
        let mac = try makeFreeMac()
        mac.ask.services.preferences.approval = .every
        let desktop = mac.ask.services.desktop
        defer { endRequest(of: desktop) }
        turnsPages()
        desktop.talk.hearPhone("Sam’s iPhone")
        desktop.words = "Next Page then Next Page"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.awaitsApproval && desktop.remaining.count == 1, "\(desktop.phase)")
        await desktop.take(utterance: stop, on: mac)
        #expect(desktop.awaitsApproval && desktop.remaining.count == 1, "\(desktop.phase)")
        #expect(desktop.talk.phone == nil)

        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: "Click Next Page", on: mac)
        #expect(desktop.awaitsApproval && desktop.remaining.isEmpty, "\(desktop.phase)")
        await desktop.take(utterance: stop, on: mac)
        #expect(!desktop.isBusy && desktop.talk.phone != nil, "\(desktop.phase)")
        #expect(windows.pressed.isEmpty)
    }

    @Test("A typed request with a word of the phone belongs to the hand, and its lock stays [control:phone-hand-owner]")
    func sharedWordKeepsTheOwner() async throws {
        let mac = try makeFreeMac()
        mac.ask.services.preferences.approval = .every
        let desktop = mac.ask.services.desktop
        defer { endRequest(of: desktop) }
        turnsPages()
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: "Click Next Page", on: mac)
        #expect(desktop.talk.isPhoneRequest)
        desktop.reset()
        desktop.words = "Click Next Page then Next Page"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.talk.isHeardByPhone && !desktop.talk.isPhoneRequest)
        await desktop.take(utterance: "stop", on: mac)
        #expect(desktop.awaitsApproval && desktop.remaining.count == 1, "\(desktop.phase)")
        #expect(desktop.talk.phone == nil)
        desktop.reset()
        desktop.words = "Click Nowhere"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.canEdit && desktop.talk.isHeardByPhone, "\(desktop.phase)")
        #expect(desktop.wordLineFacts(on: mac, isTalking: false).hasOpenWork)
    }

    @Test("A step that a phone added keeps its lock in a new request [control:phone-hand-added]")
    func addedStepKeepsTheLock() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { endRequest(of: desktop) }
        turnsPages(withSearch: true)
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: "Next Page", on: mac)
        await desktop.take(utterance: "and then Search", on: mac)
        #expect(desktop.remaining.count == 1, "\(desktop.phase)")
        desktop.talk.leavePhone()
        desktop.beginReplacement(on: mac)
        desktop.replacement = "Search"
        await desktop.startReplacement(on: mac, trusted: true)
        #expect(desktop.isBusy && !desktop.runsUnasked(on: mac), "\(desktop.phase)")
    }

    @Test("One shared word locks a request, and its other words stay free [control:phone-hand-shared]")
    func otherWordsOfTheHandStayFree() async throws {
        let (mac, desktop) = try await changedPhoneRequest("Next Page")
        defer { endRequest(of: desktop) }
        desktop.words = "Next Search"
        await desktop.find(on: mac, trusted: true)
        #expect(!desktop.runsUnasked(on: mac))
        desktop.reset()
        desktop.words = "Search"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.isBusy && desktop.runsUnasked(on: mac), "\(desktop.phase)")
    }

    @Test("After a second Change, only the words of the phone keep the lock [control:phone-hand-again]", arguments: [
        "Click Preview", "Next Page"
    ])
    func secondChangeKeepsTheFirstMarks(rest: String) async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100)
        ])])
        let desktop = mac.ask.services.desktop
        defer { endRequest(of: desktop) }
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: "Next Page", on: mac)
        desktop.talk.leavePhone()
        desktop.revise(on: mac)
        desktop.words = "Click Preview then " + desktop.words
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.awaitsApproval && windows.pressed.isEmpty, "\(desktop.phase)")
        desktop.revise(on: mac)
        #expect(desktop.words == "Click Preview; Next Page")
        desktop.words = rest
        await desktop.find(on: mac, trusted: true)
        let isOwn = rest == "Click Preview"
        #expect(windows.pressed == (isOwn ? ["Preview"] : []) && desktop.awaitsApproval != isOwn, "\(desktop.phase)")
    }

    private func changedPhoneRequest(_ words: String) async throws -> (HostSessionController, DesktopAsk) {
        let mac = try makeFreeMac()
        turnsPages(withSearch: true)
        let desktop = mac.ask.services.desktop
        desktop.talk.hearPhone("Sam’s iPhone")
        await desktop.take(utterance: words, on: mac)
        desktop.talk.leavePhone()
        desktop.revise(on: mac)
        #expect(desktop.phase == .idle && !desktop.words.isEmpty, "\(desktop.phase)")
        return (mac, desktop)
    }

    private func endRequest(of desktop: DesktopAsk) {
        desktop.reset()
        windows.state.withLock { $0.afterPress = nil }
    }

    @Test("A paused request promises what its lock allows [control:phone-hand-promise]", arguments: [true, false])
    func pausedRequestKeepsItsPromise(isFromPhone: Bool) async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        if isFromPhone {
            desktop.talk.hearPhone("Sam’s iPhone")
            await desktop.take(utterance: "Next Page", on: mac)
            #expect(desktop.awaitsApproval)
        } else {
            desktop.talk.isTrusted = true
        }
        let promise: DesktopPreferences.Approval = isFromPhone ? .every : .destructive
        #expect(desktop.promise(on: mac) == promise.promise)
    }

    @Test("A phone opens the bar and leaves the keyboard to the app in front [control:phone-no-keys]")
    func phoneTakesNoKeys() throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let panel = mac.ask.services.panel
        defer { panel.close() }
        panel.show(mac, takesKeys: false)
        let window = try #require(panel.window)
        #expect(window.isVisible && !window.isKeyWindow)
        #expect(!panel.bar.folded)
        panel.show(mac, takesKeys: false)
        #expect(!window.isKeyWindow)
        panel.fold()
        panel.show(mac, takesKeys: false)
        #expect(!panel.bar.folded && !window.isKeyWindow)
    }
}
