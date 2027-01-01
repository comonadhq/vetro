import Foundation
import ScreenCaptureKit
import Synchronization
import Testing
@testable import VetroHost

extension ScreenProof {
    static let sample = ScreenProof(
        takenAt: Date(timeIntervalSince1970: 1_798_700_000),
        place: ScreenPlace(macOSBuild: "26C91", vetroVersion: "42")
    )
}

@Suite("Screen access of the Mac")
struct HostScreenAccessTests {
    static let states: [HostScreenAccess] = [
        .notChecked, .switchOff(.notAsked), .switchOff(.asked), .switchOff(.allowedAfterRestart), .switchOn,
        .asking(wasRefused: false), .asking(wasRefused: true), .refused, .works(.sample)
    ]

    private static let isOn = HostScreenEvent.switchRead(isOn: true, hasAsked: true)
    private static let isOff = HostScreenEvent.switchRead(isOn: false, hasAsked: true)
    private static let events: [HostScreenEvent] = [
        isOn, isOff, .asked, .newStartRead(isOn: true), .newStartRead(isOn: false), .captureWaits, .captureRefused,
        .captureWorked(.sample), .captureEnded
    ]

    @Test("Only a picture that worked gives works, and each event twice is one event [control:screen-access-law]")
    func onlyAPictureGivesWorks() {
        for state in Self.states {
            for event in Self.events {
                let next = hostScreenAccess(state, after: event)
                #expect(hostScreenAccess(next, after: event) == next, "\(state) \(event)")
                if next.proof != nil {
                    #expect(event == .captureWorked(.sample) || state.proof != nil, "\(state) \(event)")
                }
            }
        }
    }

    @Test("A refusal stays until a picture works, also when the switch is on [control:screen-access-refusal]")
    func refusalWinsOverTheSwitch() {
        #expect(hostScreenAccess(.refused, after: Self.isOn) == .refused)
        #expect(hostScreenAccess(.asking(wasRefused: true), after: Self.isOn) == .asking(wasRefused: true))
        #expect(hostScreenAccess(.refused, after: .captureEnded) == .refused)
        #expect(hostScreenAccess(.refused, after: .captureWorked(.sample)) == .works(.sample))
        #expect(hostScreenAccess(.asking(wasRefused: false), after: .captureEnded) == .switchOn)
        #expect(hostScreenAccess(.works(.sample), after: .captureRefused) == .refused)
        let asksAgain: [HostScreenEvent] = [.captureWaits, .captureWaits, Self.isOn, .captureEnded]
        #expect(asksAgain.reduce(.refused) { hostScreenAccess($0, after: $1) } == .refused)
        #expect(asksAgain.reduce(.works(.sample)) { hostScreenAccess($0, after: $1) } == .switchOn)
    }

    @Test("A saved answer counts only for a switch that is on, and only at its place [control:screen-access-saved]")
    func savedAnswerNeedsTheSwitch() {
        let place = ScreenProof.sample.place
        let other = ScreenPlace(macOSBuild: "27A1", vetroVersion: "43")
        func next(_ access: HostScreenAccess, _ answer: SavedScreenAnswer?, at place: ScreenPlace) -> HostScreenAccess {
            hostScreenAccess(access, remembering: answer, at: place)
        }
        for state in Self.states where state != .switchOn {
            #expect(next(state, .worked(.sample), at: place) == state)
            #expect(next(state, .refused, at: place) == state)
        }
        #expect(next(.switchOn, .worked(.sample), at: place) == .works(.sample))
        #expect(next(.switchOn, .worked(.sample), at: other) == .switchOn)
        #expect(next(.switchOn, .refused, at: other) == .refused)
        #expect(next(.switchOn, nil, at: place) == .switchOn)
    }

    @Test("A switch that is off wins over each older answer [control:screen-access-switch]")
    func switchOffWins() {
        for state in Self.states {
            guard case .switchOff = hostScreenAccess(state, after: Self.isOff) else {
                Issue.record("\(state)")
                continue
            }
        }
        let off = HostScreenAccess.switchOff(.asked)
        #expect(hostScreenAccess(off, after: .captureRefused) == off)
        #expect(hostScreenAccess(off, after: .captureWaits) == off)
        #expect(hostScreenAccess(off, after: .newStartRead(isOn: true)) == .switchOff(.allowedAfterRestart))
        #expect(hostScreenAccess(off, after: .newStartRead(isOn: false)) == off)
        #expect(hostScreenAccess(.switchOff(.notAsked), after: .asked) == off)
        #expect(hostScreenAccess(.refused, after: .switchRead(isOn: false, hasAsked: false)) == .switchOff(.notAsked))
    }

    @Test("The row names the time of the last picture [control:screen-check-line]")
    func rowNamesTheLastPicture() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let british = Locale(identifier: "en_GB")
        func line(_ access: HostScreenAccess, after seconds: TimeInterval) -> String {
            let now = ScreenProof.sample.takenAt.addingTimeInterval(seconds)
            return screenCheckLine(for: access, now: now, calendar: calendar, locale: british)
        }
        #expect(line(.switchOn, after: 0) == "Not checked yet")
        #expect(line(.works(.sample), after: 60) == "Checked today, 6:53")
        #expect(line(.works(.sample), after: 86400).hasPrefix("Checked yesterday, "))
        #expect(line(.works(.sample), after: 5 * 86400).hasPrefix("Checked on "))
    }

    @Test("Only the refusal of macOS is a refusal [control:screen-check-error]")
    func onlyTheRefusalCounts() {
        let refused = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
        #expect(ScreenAccessCheck.result(of: refused) == .refused)
        #expect(ScreenAccessCheck.result(of: CocoaError(.userCancelled)) == .failed)
        #expect(ScreenAccessCheck.result(of: NSError(domain: "other", code: refused.code)) == .failed)
    }

    @Test("A list of displays proves nothing, only a picture does [control:screen-check-picture]")
    func checkNeedsAPictureAfterTheList() async {
        let refused = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
        #expect(await ScreenAccessCheck(display: { 1 }, picture: { _ in }).take() == .worked)
        #expect(await ScreenAccessCheck(display: { 1 }, picture: { _ in throw refused }).take() == .refused)
        #expect(await ScreenAccessCheck(display: { 1 }, picture: { _ in throw CocoaError(.userCancelled) }).take()
            == .failed)
        #expect(await ScreenAccessCheck(display: { Int?.none }, picture: { _ in }).take() == .failed)
        #expect(await ScreenAccessCheck(display: { () -> Int? in throw refused }, picture: { _ in }).take()
            == .refused)
    }
}

@Suite("Screen check of the Mac app", .timeLimit(.minutes(1)))
@MainActor
struct HostScreenCheckTests {
    @Test("A refused picture is not green until a new check works [control:host-screen-refused]")
    func refusedPictureIsNotGreen() async {
        let answer = Mutex(ScreenCheckResult.refused)
        let host = makeHost { answer.withLock { $0 } }
        await host.recheckPermissions()
        #expect(host.missingPermission == nil)

        await host.checkScreen()
        await host.recheckPermissions()
        #expect(host.missingPermission?.step == .askForScreenAgain)
        #expect(host.permissionStateWord(.screenRecording) == "Not Allowed")
        #expect(host.needsOwnerInTheMenuBar)
        #expect(host.askScreenLine != nil)

        answer.withLock { $0 = .worked }
        await host.checkScreen()
        #expect(host.missingPermission == nil)
        #expect(!host.needsOwnerInTheMenuBar)
        #expect(host.askScreenLine == nil)
        #expect(host.screenCheckLine.hasPrefix("Checked"))
    }

    @Test(
        "The last good picture counts after a restart, but not for another macOS or Vetro [control:host-screen-proof]"
    )
    func proofBelongsToItsVersion() async throws {
        let settings = HostSharingSettings.inMemory(wish: .on)
        let host = makeHost(settings: settings) { .worked }
        await host.recheckPermissions()
        await host.checkScreen()
        let proof = try #require(host.sharing.screen.proof)
        #expect(settings.screenAnswer == .worked(proof))

        let next = makeHost(settings: settings) { .failed }
        next.readScreenSwitch()
        #expect(next.sharing.screen.proof == proof)

        let updated = makeHost(settings: settings) { .failed }
        updated.sharing.screenServices.place = ScreenPlace(macOSBuild: "27A1", vetroVersion: "43")
        updated.readScreenSwitch()
        #expect(updated.sharing.screen == .switchOn)
    }

    @Test(
        "A question of macOS shows while the picture waits, and one check runs at a time [control:host-screen-question]"
    )
    func questionShowsWhileThePictureWaits() async throws {
        let gate = HostTestPauseGate()
        let checks = Mutex(0)
        let host = makeHost {
            checks.withLock { $0 += 1 }
            await gate.pauseOnce()
            return .worked
        }
        #expect(host.sharing.screenServices.questionTime == .seconds(2))
        #expect(host.sharing.screenServices.checkTime == .seconds(10))
        host.sharing.screenServices.questionTime = .milliseconds(10)
        host.sharing.screenServices.checkTime = .milliseconds(200)
        host.macPromptFinder = ScriptedPrompts(first: nil, later: .aboutTheScreen)
        await host.recheckPermissions()
        let check = Task { await host.checkScreen() }
        await gate.waitUntilPaused()
        try await waitUntilMain { host.sharing.screen.isAsking }
        #expect(host.missingPermission?.step == nil)
        #expect(host.missingPermission?.detail?.contains("choose Allow") == true)
        try await Task.sleep(for: .milliseconds(500))
        #expect(host.sharing.screenCheck == .running)
        await host.checkScreen()
        #expect(checks.withLock { $0 } == 1)

        await gate.release()
        await check.value
        #expect(host.sharing.screen.proof != nil)
    }

    @Test(
        "A check with no answer ends with its question, and later questions are not its own [control:host-screen-gone]"
    )
    func closedQuestionEndsTheSilentCheck() async throws {
        let gate = HostTestPauseGate()
        let prompts = MutablePromptBox(nil)
        let checks = Mutex(0)
        let settings = HostSharingSettings.inMemory(wish: .on)
        let host = makeHost(settings: settings) {
            let number = checks.withLock { count in
                count += 1
                return count
            }
            guard number == 1 else {
                return .worked
            }
            await gate.pauseOnce()
            return .refused
        }
        host.sharing.screenServices.questionTime = .milliseconds(5)
        host.sharing.screenServices.checkTime = .milliseconds(100)
        host.macPromptFinder = prompts
        await host.recheckPermissions()
        let silent = Task { await host.checkScreen() }
        await gate.waitUntilPaused()
        prompts.set(.aboutTheScreen)
        try await waitUntilMain { host.sharing.screen.isAsking }
        prompts.set(nil)
        try await waitUntilMain { host.sharing.screenCheck == .failed }
        #expect(host.sharing.screen == .switchOn)

        await host.checkScreen()
        let proof = try #require(host.sharing.screen.proof)
        prompts.set(OpenMacPrompt(prompt: .question, window: 8, supportsRemoteDialogAction: false))
        try await Task.sleep(for: .milliseconds(50))
        #expect(host.sharing.screen == .works(proof))
        #expect(settings.screenAnswer == .worked(proof))

        host.sharing.screenCheck = .failed
        await gate.release()
        await silent.value
        #expect(host.sharing.screen == .works(proof))
        #expect(host.sharing.screenCheck == .failed)
    }

    @Test("With the switch off, no check starts [control:host-screen-no-check]")
    func noCheckWithoutTheSwitch() async {
        let checks = Mutex(0)
        let host = makeHost(hasScreen: false) {
            checks.withLock { $0 += 1 }
            return .worked
        }
        await host.recheckPermissions()
        host.sharing.screen = .refused
        await host.checkScreen()
        #expect(checks.withLock { $0 } == 0)
        #expect(host.sharing.screen == .switchOff(.notAsked))
    }

    @Test("A refusal stays after a restart, and a switch that goes off ends each answer [control:host-screen-saved]")
    func refusalStaysAfterARestart() async {
        let settings = HostSharingSettings.inMemory(wish: .on)
        let answer = Mutex(ScreenCheckResult.worked)
        let host = makeHost(settings: settings) { answer.withLock { $0 } }
        await host.recheckPermissions()
        await host.checkScreen()
        answer.withLock { $0 = .refused }
        await host.checkScreen()

        let next = makeHost(settings: settings) { .worked }
        next.readScreenSwitch()
        #expect(next.sharing.screen == .refused)
        let unread = makeHost(settings: settings) { .worked }
        unread.macPromptFinder = ScriptedPrompts(first: nil, later: .aboutTheScreen)
        unread.sharing.screenServices.questionTime = .milliseconds(5)
        let question = unread.watchForTheScreenQuestion()
        try? await waitUntilMain { unread.sharing.screen.isAsking }
        question.cancel()
        #expect(unread.sharing.screen == .asking(wasRefused: true))
        #expect(settings.screenAnswer == .refused)
        #expect(next.missingPermission?.step == .askForScreenAgain)
        next.noteScreen(.captureWaits)
        let afterACrash = makeHost(settings: settings) { .worked }
        afterACrash.readScreenSwitch()
        #expect(afterACrash.sharing.screen == .refused)

        await next.checkScreen()
        next.noteScreen(.captureWaits)
        next.noteScreen(.captureEnded)
        next.readScreenSwitch()
        #expect(next.sharing.screen == .switchOn)
        #expect(settings.screenAnswer == nil)

        await next.checkScreen()
        #expect(settings.screenAnswer != nil)
        next.noteScreen(.switchRead(isOn: false, hasAsked: true))
        next.readScreenSwitch()
        #expect(next.sharing.screen == .switchOn)
        #expect(settings.screenAnswer == nil)
    }

    @Test("A check that fails says so, and a later picture ends that line [control:host-screen-failed]")
    func failedCheckSaysSo() async {
        let host = makeHost { .failed }
        host.sharing.screen = .works(.sample)
        await host.checkScreen()
        #expect(host.screenCheckLine == "No picture. Try again.")
        #expect(host.sharing.screen == .works(.sample))
        host.noteScreenWorked()
        #expect(host.screenCheckLine.hasPrefix("Checked"))
    }

    @Test("A check with no answer ends, and its late answer does not end a newer check [control:host-screen-silent]")
    func silentCheckEnds() async throws {
        let gate = HostTestPauseGate()
        let checks = Mutex(0)
        let host = makeHost {
            let number = checks.withLock { count in
                count += 1
                return count
            }
            guard number == 1 else {
                return .worked
            }
            await gate.pauseOnce()
            return .failed
        }
        host.sharing.screenServices.checkTime = .milliseconds(20)
        await host.recheckPermissions()
        let silent = Task { await host.checkScreen() }
        await gate.waitUntilPaused()
        try await waitUntilMain { host.sharing.screenCheck == .failed }

        await host.checkScreen()
        #expect(host.sharing.screen.proof != nil)
        await gate.release()
        await silent.value
        #expect(host.sharing.screenCheck == .idle)
        #expect(host.sharing.screen.proof != nil)
    }

    @Test("The setup looks by itself one time after the click, and never again [control:host-screen-due]")
    func setupLooksByItselfOneTime() async {
        let settings = HostSharingSettings.inMemory()
        let checks = Mutex(0)
        func makeSetup() -> HostSessionController {
            let host = makeHost(settings: settings) {
                checks.withLock { $0 += 1 }
                return .failed
            }
            host.readScreenSwitch()
            return host
        }
        let host = makeSetup()
        await host.checkScreenIfDue()
        #expect(checks.withLock { $0 } == 0)

        host.noteScreenRecordingRequest()
        let afterTheRestart = makeSetup()
        await afterTheRestart.checkScreenIfDue()
        #expect(checks.withLock { $0 } == 1)
        afterTheRestart.noteScreen(.captureWaits)
        afterTheRestart.noteScreen(.captureEnded)
        await afterTheRestart.checkScreenIfDue()

        let afterAnUpdate = makeSetup()
        afterAnUpdate.sharing.screenServices.place = ScreenPlace(macOSBuild: "27A1", vetroVersion: "43")
        await afterAnUpdate.checkScreenIfDue()
        #expect(checks.withLock { $0 } == 1)
    }

    @Test("Only a new question that can be about the screen counts [control:host-screen-other]", arguments: [
        ScriptedPrompts(first: .aboutTheScreen, later: .aboutTheScreen),
        ScriptedPrompts(first: nil, later: OpenMacPrompt(prompt: .question, window: 8)),
        ScriptedPrompts(first: nil, later: OpenMacPrompt(prompt: .password, window: 8)),
        ScriptedPrompts(first: nil, later: nil)
    ])
    func otherQuestionsDoNotCount(prompts: ScriptedPrompts) async throws {
        let gate = HostTestPauseGate()
        let host = makeHost {
            await gate.pauseOnce()
            return .worked
        }
        host.sharing.screenServices.questionTime = .milliseconds(5)
        host.macPromptFinder = prompts
        await host.recheckPermissions()
        let check = Task { await host.checkScreen() }
        await gate.waitUntilPaused()
        try await waitUntilMain { prompts.looks >= 5 }
        #expect(!host.sharing.screen.isAsking)
        await gate.release()
        await check.value
    }

    @Test("A phone that gets no picture marks the icon also in a Session [control:host-menu-sign]")
    func iconHasItsMarkInASession() {
        let host = makeHost { .worked }
        host.sharing.screen = .works(.sample)
        #expect(host.menuSign == .normal)
        host.isSharingBadgeVisible = true
        #expect(host.menuSign == .sharing)
        for access in [HostScreenAccess.refused, .asking(wasRefused: false), .switchOff(.asked)] {
            host.sharing.screen = access
            #expect(host.menuSign == .needsOwner)
            host.isCaptureActive = true
            #expect(host.menuSign == .sharing)
            host.isCaptureActive = false
        }
        host.isSharingBadgeVisible = false
        #expect(host.menuSign == .needsOwner)
    }

    private func makeHost(
        settings: HostSharingSettings = .inMemory(wish: .on),
        hasScreen: Bool = true,
        take: @escaping @Sendable () async -> ScreenCheckResult
    ) -> HostSessionController {
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            sharingSettings: settings,
            screenRecordingChecker: StubScreenRecordingChecker(granted: hasScreen)
        )
        host.sharing.devices = .loaded(count: 1)
        host.sharing.screenServices = HostScreenServices(
            check: ScreenAccessCheck(take: take),
            place: ScreenProof.sample.place
        )
        return host
    }
}

extension HostScreenCheckTests {
    @Test("A check beside an open question waits for the same question [control:host-screen-beside]")
    func checkWaitsForTheQuestionOfAnotherPicture() async throws {
        let gate = HostTestPauseGate()
        let prompts = MutablePromptBox(.aboutTheScreen)
        let host = makeHost {
            await gate.pauseOnce()
            return .failed
        }
        host.sharing.screenServices.questionTime = .milliseconds(5)
        host.sharing.screenServices.checkTime = .milliseconds(50)
        host.macPromptFinder = prompts
        await host.recheckPermissions()
        host.noteScreen(.captureWaits)
        let check = Task { await host.checkScreen() }
        await gate.waitUntilPaused()
        try await Task.sleep(for: .milliseconds(300))
        #expect(host.sharing.screenCheck == .running)
        #expect(host.sharing.screen.isAsking)

        prompts.set(nil)
        try await waitUntilMain { host.sharing.screenCheck == .failed }
        #expect(host.sharing.screen == .switchOn)
        await gate.release()
        await check.value
    }
}

extension OpenMacPrompt {
    static let aboutTheScreen = OpenMacPrompt(prompt: .question, window: 7, supportsRemoteDialogAction: false)
}

final class ScriptedPrompts: MacPromptFinding {
    private let first: OpenMacPrompt?
    private let later: OpenMacPrompt?
    private let count = Mutex(0)

    init(first: OpenMacPrompt?, later: OpenMacPrompt?) {
        (self.first, self.later) = (first, later)
    }

    var looks: Int {
        count.withLock { $0 }
    }

    func openPrompt() -> OpenMacPrompt? {
        count.withLock { count in
            count += 1
            return count
        } == 1 ? first : later
    }
}
