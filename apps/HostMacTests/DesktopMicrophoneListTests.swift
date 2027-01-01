import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import VetroHost

@MainActor
@Suite("The list of microphones follows the devices", .serialized, .timeLimit(.minutes(1)))
struct DesktopMicrophoneListTests {
    private let suite = DesktopAskTests()
    nonisolated static let desk = DictationMicrophone(id: "desk", name: "Desk Microphone", device: 1)
    nonisolated static let phone = DictationMicrophone(
        id: "phone",
        name: "Kitchen iPhone",
        device: 2,
        isPhone: true
    )
    nonisolated static let headset = DictationMicrophone(id: "headset", name: "Headset", device: 3)

    @Test(
        "The list names the automatic one, sets an iPhone apart, keeps a lost one [control:desktop-mic-list]"
    )
    func choices() {
        let desk = Self.desk, phone = Self.phone
        let all = MicrophoneChoices([phone, desk], automatic: desk, chosen: nil)
        #expect(all.automaticTitle == "Automatic (Desk Microphone)")
        #expect(all.mac == [desk] && all.phones == [phone] && all.missing == nil && !all.isEmpty)
        let lost = MicrophoneChoices.Missing(id: "phone", name: "Kitchen iPhone", isPhone: true)
        #expect(MicrophoneChoices([desk, phone], automatic: desk, chosen: lost).missing == nil)
        #expect(MicrophoneChoices([desk], automatic: desk, chosen: lost).missing?
            .title == "Your iPhone isn’t here now")
        let headset = MicrophoneChoices.Missing(id: "x", name: "Headset", isPhone: false)
        #expect(MicrophoneChoices([desk], automatic: nil, chosen: headset).missing?.title == "Headset isn’t here now")
        #expect(MicrophoneChoices([], automatic: nil, chosen: nil).isEmpty)
        #expect(MicrophoneChoices([], automatic: nil, chosen: nil).automaticTitle == "Automatic")
    }

    @Test("A lost iPhone keeps its place, and only a click takes another microphone [control:desktop-mic-lost]")
    func lostPhone() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        let present = Mutex([Self.desk, Self.phone])
        options.microphones.available = { present.withLock { $0 } }
        options.microphones.automatic = { Self.desk }
        let backend = FakeDictationBackend()
        options.speech.openInput = { _ in backend }
        options.choose(microphone: "phone")
        #expect(options.input == "phone" && options.inputName == "Kitchen iPhone" && options.inputIsPhone)
        present.withLock { $0 = [Self.desk] }
        backend.setStartError(.audioEngineFailed("Microphone disconnected"))
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        await desktop.pressMicrophone(on: mac)
        try await suite.waitUntil { desktop.talk.notice != nil }
        let line = try #require(desktop.noticeLine(on: mac))
        #expect(line.text == "Your iPhone isn’t here now. Lock it and keep it near this Mac.")
        #expect(line.ways.map(\.title) == ["Use Desk Microphone", "Try Again"])
        #expect(options.input == "phone")
        backend.setStartError(nil)
        await desktop.take(line.ways[0], on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(options.input == "desk" && options.inputName == "Desk Microphone" && desktop.talk.notice == nil)
    }

    @Test("A new default after the click changes nothing for the named microphone [control:desktop-mic-stays]")
    func namedMicrophoneStays() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        let automatic = Mutex(Self.desk)
        options.microphones.available = { [Self.desk, Self.headset] }
        options.microphones.automatic = { automatic.withLock { $0 } }
        let backend = FakeDictationBackend()
        var opened: [String] = []
        options.speech.openInput = {
            opened.append($0.uid)
            return backend
        }
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        await desktop.take(.microphone(Self.desk), on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        let first = try #require(backend.latestSession)
        automatic.withLock { $0 = Self.headset }
        desktop.talk.ear.cancel()
        try await suite.waitUntil { backend.latestSession !== first && desktop.talk.ear.phase == .listening }
        #expect(opened == ["desk", "desk"] && options.input == "desk")
    }

    @Test(
        "The button opens the microphone that it names, or it names a new one [control:desktop-mic-named]",
        arguments: [true, false]
    )
    func namedMicrophone(isStillHere: Bool) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        let headset = DictationMicrophone(id: "headset", name: "Headset", device: 3)
        let present = Mutex([Self.desk, Self.phone])
        let automatic = Mutex(Self.desk)
        options.microphones.available = { present.withLock { $0 } }
        options.microphones.automatic = { automatic.withLock { $0 } }
        let backend = FakeDictationBackend()
        var opened: [String] = []
        options.speech.openInput = {
            opened.append($0.uid)
            return backend
        }
        options.choose(microphone: "phone")
        present.withLock { $0 = [Self.desk] }
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        desktop.fail(.audioEngineFailed("Microphone disconnected"), on: mac)
        let line = try #require(desktop.noticeLine(on: mac))
        #expect(line.ways.map(\.title) == ["Use Desk Microphone", "Try Again"])

        automatic.withLock { $0 = headset }
        present.withLock { $0 = isStillHere ? [Self.desk, headset] : [headset] }
        await desktop.take(line.ways[0], on: mac)
        if isStillHere {
            try await suite.waitUntil { desktop.talk.ear.phase == .listening }
            #expect(opened == ["desk"] && options.input == "desk" && options.inputName == "Desk Microphone")
        } else {
            #expect(desktop.noticeLine(on: mac)?.ways.map(\.title) == ["Use Headset", "Try Again"])
            #expect(!desktop.isListening && opened.isEmpty && options.input == "phone")
        }
    }

    struct Inputs: Sendable {
        static let named = "Use Desk Microphone"
        static let saved = "Use This Mac’s Microphone"

        let chosen: String
        let automatic: DictationMicrophone
        let present: [DictationMicrophone]
        let button: String?
        let opens: String
    }

    @Test(
        "After a phone left, the button opens a microphone of the Mac, not an iPhone [control:desktop-end-phone]",
        arguments: [
            Inputs(chosen: "phone", automatic: phone, present: [phone, desk], button: Inputs.named, opens: "desk"),
            Inputs(chosen: "", automatic: phone, present: [phone, desk], button: Inputs.named, opens: "desk"),
            Inputs(chosen: "desk", automatic: headset, present: [headset, desk], button: Inputs.saved, opens: "desk"),
            Inputs(chosen: "", automatic: headset, present: [phone, headset], button: Inputs.saved, opens: ""),
            Inputs(chosen: "phone", automatic: phone, present: [phone], button: nil, opens: "")
        ]
    )
    func afterAPhone(_ inputs: Inputs) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        options.microphones.available = { inputs.present }
        options.microphones.automatic = { inputs.automatic }
        let backend = FakeDictationBackend()
        var opened: [String] = []
        options.speech.openInput = {
            opened.append($0.uid)
            return backend
        }
        options.choose(microphone: inputs.chosen)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        desktop.talk.hearPhone("Sam’s iPhone")
        desktop.beginTalk(on: mac) { _ in FakeDictationBackend() }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        desktop.phoneLeft("Sam’s iPhone", isFinishing: false, on: mac)
        let line = try #require(desktop.noticeLine(on: mac))
        #expect(line.text == "Sam’s iPhone stopped listening.")
        #expect(line.ways.map(\.title) == (inputs.button.map { [$0] } ?? []))
        guard let way = line.ways.first else { return }
        await desktop.take(way, on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(opened == [inputs.opens] && options.input == inputs.opens)
    }

    @Test("A choice of an older version gets its name at the next talk [control:desktop-mic-name]")
    func olderChoice() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        options.microphones.available = { [Self.desk, Self.phone] }
        options.speech.openInput = { _ in FakeDictationBackend() }
        options.input = "phone"
        #expect(options.inputName.isEmpty && !options.inputIsPhone)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        await desktop.pressMicrophone(on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(options.input == "phone" && options.inputName == "Kitchen iPhone" && options.inputIsPhone)
    }

    @Test("An iPhone that arrives while the page is open shows in the list [control:desktop-mic-follows]")
    func arrives() async throws {
        let mac = try suite.makeMac()
        let options = mac.ask.services.preferences
        let present = Mutex([Self.desk])
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        options.microphones.available = { present.withLock { $0 } }
        options.microphones.changes = { changes }
        let followed = MicrophoneList(options)
        let follow = Task { await followed.follow() }
        defer { follow.cancel() }
        try await suite.waitUntil { followed.choices.mac == [Self.desk] }
        #expect(followed.choices.phones.isEmpty)
        present.withLock { $0 = [Self.desk, Self.phone] }
        change.yield()
        try await suite.waitUntil { followed.choices.phones == [Self.phone] }
    }

    @Test(
        "The page gives the steps of Apple for an iPhone and never says to unlock it [control:desktop-mic-steps]",
        .enabled(if: FullRun.isOn)
    )
    func steps() throws {
        let size = CGSize(width: 520, height: 420)
        let page = VStack { DesktopPhoneMicrophoneSteps {} }.padding(16)
        let text = try visibleText(of: page, size: size, expecting: [
            "stand it on its side near this Mac with its cameras toward you",
            "If you unlock the iPhone, it stops listening",
            "Personal Hotspot must be off", "For Calls and Other Mac Apps", "Open Sound Settings"
        ])
        #expect(text.showsAll, "\(text)")
        #expect(text.lacks("Unlock the iPhone, keep"))
    }
}
