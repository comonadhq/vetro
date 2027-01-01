import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("The microphone of the phone for the Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MicrophoneTests {
    private let call = MicrophoneListener(id: 1, name: "Call")

    @Test("The voice goes to the Mac only after a tap on Allow [control:client-mic-allow]")
    func voiceNeedsATap() async throws {
        let voice = FakeVoice()
        let phone = try await phone(with: voice)
        let store = phone.store
        try await listen(1, [call], on: phone)
        #expect(store.microphoneQuestion.map(MicrophoneBannerView.names) == "Call")
        #expect(voice.starts == 0)
        voice.waits = true
        allow(on: store)
        try await waitForClientCondition(label: "the start") { voice.starts == 1 }
        voice.speak(Data([0]))
        voice.finishFirst(fails: false)
        try await waitForClientCondition(label: "the microphone") { store.microphonePhase == .on }
        voice.speak(Data([1]))
        voice.speak(Data([2]))
        try await waitForClientCondition(label: "two packets") { await packets(of: phone).count == 2 }
        let sent = await packets(of: phone)
        #expect(sent.map(\.sequence) == [1, 2])
        #expect(sent.map(\.payload) == [Data([1]), Data([2])])
        let areVoice = sent.allSatisfy(\.isVoice)
        #expect(areVoice)
        #expect(await answers(of: phone) == [.microphone(isOn: true, revision: 1)])

        store.stopMicrophone()
        voice.speak(Data([3]))
        try await waitForClientCondition(label: "the answer") { await answers(of: phone).count == 2 }
        #expect(await answers(of: phone).last == .microphone(isOn: false, revision: 1))
        #expect(await packets(of: phone).count == 2)
        #expect(voice.log == ["badge", "start", "stop", "no badge"])
        await store.disconnect(reason: "test complete")
    }

    @Test("Each end stops the microphone, and no more voice goes out [control:client-mic-end]", arguments: End.allCases)
    private func eachEndStopsTheMicrophone(end: End) async throws {
        let voice = FakeVoice()
        let phone = try await phone(with: voice)
        let store = phone.store
        try await listen(1, [call], on: phone)
        allow(on: store)
        try await waitForClientCondition(label: "the microphone") { store.microphonePhase == .on }
        switch end {
        case .noApp: try await listen(2, [], on: phone)
        case .newApp: try await listen(2, [call, .others], on: phone)
        case .background: await store.handleScenePhaseChange(.background)
        case .interruption: voice.end()
        case .dictation: await store.startDictation()
        case .viewOnly:
            try await phone.transport.enqueueInbound(.control(.setInputEnabled(false)))
            try await waitForClientCondition(label: "View-Only") { !store.isEffectiveInputEnabled }
        case .disconnect: await store.disconnect(reason: "test complete")
        }
        try await waitForClientCondition(label: "the stop") { voice.stops >= 1 }
        voice.speak(Data([9]))
        await store.sendQueueTail?.value
        #expect(await packets(of: phone).isEmpty)
        #expect(store.microphonePhase != .on)
        #expect((store.microphoneQuestion != nil) == [.newApp, .interruption, .dictation].contains(end))
        await store.disconnect(reason: "test complete")
    }

    @Test("A system question keeps the start, and an old start changes nothing [control:client-mic-start]")
    func systemQuestionKeepsTheStart() async throws {
        let voice = FakeVoice()
        voice.waits = true
        let phone = try await phone(with: voice)
        let store = phone.store
        try await listen(1, [call], on: phone)
        allow(on: store)
        try await waitForClientCondition(label: "the start") { voice.starts == 1 }
        await store.handleScenePhaseChange(.inactive)
        #expect(store.microphonePhase == .starts)
        try await listen(2, [call, .others], on: phone)
        allow(on: store)
        try await waitForClientCondition(label: "the second start") { voice.starts == 2 }
        voice.finishFirst(fails: true)
        await Task.yield()
        #expect(store.microphonePhase == .starts)
        #expect(!store.productivity.devices.microphone.hasProblem)
        voice.finishFirst(fails: false)
        try await waitForClientCondition(label: "the microphone") { store.microphonePhase == .on }
        await store.disconnect(reason: "test complete")
    }

    @Test("A Session that ends during the start leaves no capture on [control:client-mic-late]")
    func lateStartStops() async throws {
        for endsSession in [true, false] {
            let voice = FakeVoice()
            voice.waits = true
            let phone = try await phone(with: voice)
            let store = phone.store
            try await listen(1, [call], on: phone)
            allow(on: store)
            try await waitForClientCondition(label: "the start") { voice.starts == 1 }
            if endsSession {
                await store.disconnect(reason: "test complete")
            } else {
                store.stopMicrophone()
            }
            #expect(voice.log == ["badge", "start", "no badge"])
            voice.finishFirst(fails: false)
            try await waitForClientCondition(label: "the late stop") { voice.stops == 1 }
            #expect(store.microphonePhase == .off)
            #expect(store.productivity.devices.microphone.voice == nil)
            await store.disconnect(reason: "test complete")
            #expect(voice.stops == 1)
        }
    }

    @Test("The end of a Session stops the capture before it waits for the network [control:client-mic-first]")
    func endStopsTheCaptureFirst() async throws {
        let voice = FakeVoice()
        let phone = try await phone(with: voice)
        let store = phone.store
        try await listen(1, [call], on: phone)
        allow(on: store)
        try await waitForClientCondition(label: "the microphone") { store.microphonePhase == .on }
        await store.sendQueueTail?.value
        await phone.transport.armStallNextWrite()
        store.enqueueInputEvents([.key(scancode: 13, isDown: true, modifiers: [])])
        var isOver = false
        let end = Task {
            await store.disconnect(reason: "test complete")
            isOver = true
        }
        try await waitForClientCondition(label: "the end") { !store.connectionState.isConnected }
        #expect(voice.log == ["badge", "start", "stop", "no badge"])
        #expect(!isOver)
        await phone.transport.close()
        await end.value
    }

    @Test("Without a badge on the screen, the capture never starts [control:client-mic-no-badge]")
    func noBadgeNoCapture() async throws {
        let voice = FakeVoice()
        voice.hasScreen = false
        let phone = try await phone(with: voice)
        let store = phone.store
        try await listen(1, [call], on: phone)
        allow(on: store)
        try await waitForClientCondition(label: "the answer") {
            await answers(of: phone) == [.microphone(isOn: false, revision: 1)]
        }
        #expect(voice.log.isEmpty)
        #expect(store.productivity.devices.microphone.hasProblem)
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "The red badge is in a window above each page, and only the badge takes a touch [control:client-mic-badge]"
    )
    func badgeIsAboveEachPage() async throws {
        let phone = try await phone(with: FakeVoice())
        let store = phone.store
        let badge = MicrophoneBadgeWindow()
        #expect(badge.show(for: store))
        let window = try #require(badge.window)
        #expect(window.windowLevel > .alert)
        #expect(!window.isHidden)
        #expect(!window.isKeyWindow)
        try await waitForClientCondition(label: "the place of the badge") { window.badgeFrame.width >= 44 }
        let place = window.badgeFrame
        #expect(place.width < window.bounds.width)
        #expect(abs(place.midX - window.bounds.midX) < 1)
        #expect(window.hitTest(CGPoint(x: place.midX, y: place.midY), with: nil) != nil)
        #expect(window.hitTest(CGPoint(x: 4, y: window.bounds.midY), with: nil) == nil)

        store.screenState.topRow = 52
        try await waitForClientCondition(label: "a free bar of the gamepad") {
            abs(window.badgeFrame.minY - place.minY - 52) < 1
        }
        let covers = WindowPrivacyCoverCoordinator()
        covers.installCoversSynchronously(in: [window])
        #expect(!covers.hasInstalledCover)
        badge.hide()
        #expect(badge.window == nil)
        #expect(window.isHidden)
        await store.disconnect(reason: "test complete")
    }

    @Test("A hidden phone never starts the microphone by itself [control:client-mic-hidden]")
    func hiddenPhoneStaysSilent() async throws {
        let voice = FakeVoice()
        let phone = try await phone(with: voice)
        let store = phone.store
        try await listen(1, [call], on: phone)
        allow(on: store)
        try await waitForClientCondition(label: "the microphone") { store.microphonePhase == .on }
        try await listen(2, [], on: phone)
        await store.handleScenePhaseChange(.background)
        try await listen(3, [call], on: phone)
        #expect(store.microphonePhase == .asks(MicrophoneQuestion(revision: 3, listeners: [call])))
        #expect(voice.starts == 1)
        #expect(store.microphoneQuestion == nil)
        await store.disconnect(reason: "test complete")
    }

    @Test("A microphone that does not start says so and asks again [control:client-mic-problem]")
    func problemAsksAgain() async throws {
        let voice = FakeVoice()
        voice.fails = true
        let phone = try await phone(with: voice)
        let store = phone.store
        try await listen(1, [.others], on: phone)
        #expect(store.microphoneQuestion.map(MicrophoneBannerView.names) == "A Mac app")
        allow(on: store)
        try await waitForClientCondition(label: "the problem") { store.productivity.devices.microphone.hasProblem }
        #expect(store.microphoneQuestion.map(MicrophoneBannerView.names) == "A Mac app")
        try await waitForClientCondition(label: "the answer") { await answers(of: phone).count == 1 }
        #expect(await answers(of: phone) == [.microphone(isOn: false, revision: 1)])
        await store.disconnect(reason: "test complete")
    }

    @Test("Without a real microphone, the phone offers no feature to the Mac [control:client-mic-offer]")
    func phoneOffersNothingWithoutCapture() async throws {
        let plain = try await makeDisplayFocusClientFixture(features: .v1Baseline.union(.microphone))
        #expect(plain.store.negotiatedProtocolFeatures?.contains(.microphone) == false)
        let ready = try await phone(with: FakeVoice())
        #expect(ready.store.negotiatedProtocolFeatures?.contains(.microphone) == true)
        let withoutDevice = try await phone(with: FakeVoice(), hostFeatures: .v1Baseline)
        #expect(withoutDevice.store.negotiatedProtocolFeatures?.contains(.microphone) == false)
        for phone in [plain, ready, withoutDevice] {
            await phone.store.disconnect(reason: "test complete")
        }
    }

    @Test("Each function with the word microphone is a part of dictation [control:client-mic-no-function]")
    func noFunctionOffersTheMicrophone() {
        let results = FunctionResults(query: "microphone", macs: [], facts: FunctionFacts(isConnected: true))
        #expect(Set(results.all.map(\.id)) == ["dictation", "dictationLanguages"])
    }

    private func allow(on store: WorkspaceStore) {
        guard let question = store.microphoneQuestion else {
            return
        }
        store.microphoneQuestionShows(question, at: 0)
        store.allowMicrophone(question, at: ClientMicrophone.restSeconds)
    }

    private func listen(
        _ revision: UInt32,
        _ listeners: [MicrophoneListener],
        on phone: DisplayFocusClientFixture
    ) async throws {
        let before = phone.store.microphonePhase
        let list = MicrophoneListeners(revision: revision, all: listeners)
        try await phone.transport.enqueueInbound(.control(.device(.microphoneListeners(list))))
        try await waitForClientCondition(label: "the list") { phone.store.microphonePhase != before }
    }

    private func packets(of phone: DisplayFocusClientFixture) async -> [AudioFramePacket] {
        await phone.transport.sentFrames.compactMap { frame in
            frame.channel == .audio ? try? AudioFramePacket.decode(frame.payload) : nil
        }
    }

    private func answers(of phone: DisplayFocusClientFixture) async -> [DeviceMessage] {
        await phone.transport.sentControlMessages.compactMap { message in
            if case let .device(answer) = message, case .microphone = answer { answer } else { nil }
        }
    }
}

extension MicrophoneTests {
    @Test("Allow needs the same question on the screen for 0.7 seconds [control:client-mic-exact]")
    func allowNeedsTheShownQuestion() async throws {
        let voice = FakeVoice()
        let phone = try await phone(with: voice)
        let store = phone.store
        try await listen(1, [call], on: phone)
        let first = try #require(store.microphoneQuestion)
        store.allowMicrophone(first, at: 100)
        store.microphoneQuestionShows(first, at: 100)
        store.allowMicrophone(first, at: 100.6)
        #expect(store.microphonePhase == .asks(first))

        try await listen(2, [call, .others], on: phone)
        let second = try #require(store.microphoneQuestion)
        store.allowMicrophone(first, at: 101)
        store.allowMicrophone(second, at: 101)
        store.microphoneQuestionShows(second, at: 101)
        store.allowMicrophone(first, at: 102)
        store.allowMicrophone(second, at: 101.6)
        store.microphoneQuestionHides(second)
        store.allowMicrophone(second, at: 102)
        #expect(store.microphonePhase == .asks(second))
        #expect(voice.starts == 0)

        store.microphoneQuestionShows(second, at: 102)
        store.allowMicrophone(second, at: 102.7)
        try await waitForClientCondition(label: "the microphone") { store.microphonePhase == .on }
        await store.disconnect(reason: "test complete")
    }

    @Test("The banner counts the time only while it is on the screen [control:client-mic-shown]")
    func bannerCountsItsTime() async throws {
        let phone = try await phone(with: FakeVoice())
        let store = phone.store
        try await listen(1, [call], on: phone)
        let question = try #require(store.microphoneQuestion)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 300)) { window in
            window.rootViewController = UIHostingController(rootView: MicrophoneBannerView(
                store: store,
                question: question
            ))
            window.makeKeyAndVisible()
            for (isCovered, isCounted) in [(false, true), (true, false), (false, true)] {
                await store.setModalPresented(isCovered)
                try await waitForClientCondition(label: "the time of the banner") {
                    window.layoutIfNeeded()
                    return (store.productivity.devices.microphone.shown?.question == store.microphoneQuestion)
                        == isCounted
                }
            }
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("A question that fades out starts no time for the next one [control:client-mic-fading]")
    func fadingQuestionKeepsItsTime() async throws {
        let phone = try await phone(with: FakeVoice())
        let store = phone.store
        try await listen(1, [call], on: phone)
        let first = try #require(store.microphoneQuestion)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 300)) { window in
            window.rootViewController = UIHostingController(rootView: MicrophoneBannerView(
                store: store,
                question: first
            ))
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the first question") {
                store.productivity.devices.microphone.shown?.question == first
            }
            try await listen(2, [call, .others], on: phone)
            #expect(store.microphoneQuestion != first)
            try await waitForClientCondition(label: "the end of the first question") {
                store.productivity.devices.microphone.shown?.question != first
            }
            #expect(store.productivity.devices.microphone.shown == nil)
        }
        await store.disconnect(reason: "test complete")
    }
}

extension MicrophoneTests {
    @Test("A double tap on Allow does not stop the microphone on its badge [control:client-mic-badge-rest]")
    func doubleTapKeepsTheMicrophone() async throws {
        let phone = try await phone(with: FakeVoice())
        let store = phone.store
        try await listen(1, [call], on: phone)
        allow(on: store)
        store.stopMicrophoneOnTheBadge()
        try await waitForClientCondition(label: "the microphone") { store.microphonePhase == .on }
        store.stopMicrophoneOnTheBadge(at: .now + TapRest.time)
        #expect(store.microphonePhase != .on)
        await store.disconnect(reason: "test complete")
    }
}

@MainActor
private func phone(
    with voice: FakeVoice,
    hostFeatures: ProtocolFeatureSet = .v1Baseline.union(.microphone)
) async throws -> DisplayFocusClientFixture {
    try await makeDisplayFocusClientFixture(
        features: hostFeatures,
        productivityConfig: ClientProductivityConfiguration(
            dictationBackend: FakeDictationBackend(),
            callMicrophone: CallMicrophone(capture: voice, badge: voice)
        )
    )
}

private enum End: CaseIterable {
    case noApp
    case newApp
    case background
    case interruption
    case dictation
    case viewOnly
    case disconnect
}

@MainActor
private final class FakeVoice: VoiceCapturing, MicrophoneBadgeShowing {
    private(set) var log: [String] = []
    var fails = false
    var waits = false
    var hasScreen = true
    private var waiting: [CheckedContinuation<Void, any Error>] = []
    private var onPacket: (@MainActor (Data) -> Void)?
    private var onEnd: (@MainActor () -> Void)?

    var starts: Int {
        log.count { $0 == "start" }
    }

    var stops: Int {
        log.count { $0 == "stop" }
    }

    func start(
        onPacket: @escaping @MainActor (Data) -> Void,
        onEnd: @escaping @MainActor () -> Void
    ) async throws -> any RunningVoice {
        log.append("start")
        guard !fails else {
            throw CancellationError()
        }
        self.onPacket = onPacket
        if waits {
            try await withCheckedThrowingContinuation { waiting.append($0) }
        }
        self.onEnd = onEnd
        return FakeRunningVoice { [weak self] in self?.log.append("stop") }
    }

    func show(for _: WorkspaceStore) -> Bool {
        if hasScreen {
            log.append("badge")
        }
        return hasScreen
    }

    func hide() {
        if log.last(where: { $0.hasSuffix("badge") }) == "badge" {
            log.append("no badge")
        }
    }

    func finishFirst(fails: Bool) {
        let start = waiting.removeFirst()
        if fails {
            start.resume(throwing: CancellationError())
        } else {
            start.resume()
        }
    }

    func speak(_ payload: Data) {
        onPacket?(payload)
    }

    func end() {
        onEnd?()
    }
}

@MainActor
private final class FakeRunningVoice: RunningVoice {
    private let onStop: @MainActor () -> Void

    init(onStop: @escaping @MainActor () -> Void) {
        self.onStop = onStop
    }

    func stop() {
        onStop()
    }
}
