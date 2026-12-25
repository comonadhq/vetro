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
        allow(on: store)
        try await waitForClientCondition(label: "the microphone") { store.microphonePhase == .on }
        voice.speak(Data([1]))
        voice.speak(Data([2]))
        try await waitForClientCondition(label: "two packets") { await packets(of: phone).count == 2 }
        let sent = await packets(of: phone)
        #expect(sent.map(\.sequence) == [0, 1])
        #expect(sent.map(\.payload) == [Data([1]), Data([2])])
        let areVoice = sent.allSatisfy(\.isVoice)
        #expect(areVoice)
        #expect(await answers(of: phone) == [.microphone(isOn: true, revision: 1)])

        store.stopMicrophone()
        voice.speak(Data([3]))
        try await waitForClientCondition(label: "the answer") { await answers(of: phone).count == 2 }
        #expect(await answers(of: phone).last == .microphone(isOn: false, revision: 1))
        #expect(await packets(of: phone).count == 2)
        #expect(voice.stops == 1)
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
        store.microphoneQuestionShows(nil)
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
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 300)) { window in
            window.rootViewController = UIHostingController(rootView: MicrophoneBannerView(store: store))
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
        await plain.store.disconnect(reason: "test complete")
        await ready.store.disconnect(reason: "test complete")
    }

    private func phone(with voice: FakeVoice) async throws -> DisplayFocusClientFixture {
        try await makeDisplayFocusClientFixture(
            features: .v1Baseline.union(.microphone),
            productivityConfig: ClientProductivityConfiguration(voiceCapture: voice)
        )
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
            if case let .device(answer) = message { answer } else { nil }
        }
    }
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
private final class FakeVoice: VoiceCapturing {
    private(set) var starts = 0
    private(set) var stops = 0
    var fails = false
    var waits = false
    private var waiting: [CheckedContinuation<Void, any Error>] = []
    private var onPacket: (@MainActor (Data) -> Void)?
    private var onEnd: (@MainActor () -> Void)?

    func start(
        onPacket: @escaping @MainActor (Data) -> Void,
        onEnd: @escaping @MainActor () -> Void
    ) async throws {
        starts += 1
        guard !fails else {
            throw CancellationError()
        }
        if waits {
            try await withCheckedThrowingContinuation { waiting.append($0) }
        }
        self.onPacket = onPacket
        self.onEnd = onEnd
    }

    func finishFirst(fails: Bool) {
        let start = waiting.removeFirst()
        if fails {
            start.resume(throwing: CancellationError())
        } else {
            start.resume()
        }
    }

    func stop() {
        stops += 1
    }

    func speak(_ payload: Data) {
        onPacket?(payload)
    }

    func end() {
        onEnd?()
    }
}
