import AVFoundation
import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Key Feedback", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct KeyFeedbackTests {
    @MainActor
    final class Recorder: KeyFeedbackPlaying {
        var played: [KeySound] = []
        var prepareCount = 0
        var eventsAtFirstSound: Int?
        var countEvents: () -> Int = { 0 }

        func prepare(_ feedback: KeyFeedback) {
            prepareCount += feedback == .off ? 0 : 1
        }

        func play(_ sounds: [KeySound], as _: KeyFeedback) {
            eventsAtFirstSound = eventsAtFirstSound ?? countEvents()
            played += sounds
        }
    }

    @Test("Each effect has its sound, and a release has none [control:key-feedback-kinds]")
    func kindsOfSounds() {
        let shift = MacKeyboardView.Role.modifier(.shift)
        let cases: [([KeyTouchEngine.Effect], [KeySound])] = [
            ([.press(type("a"))], [.letter]),
            ([.press(type("delete")), .repeatPress(type("delete"))], [.delete, .delete]),
            ([.press(type("space"))], [.wide]),
            ([.press(.system(.missionControl))], [.wide]),
            ([.press(shift)], [.wide]),
            ([.hold(.modifier(.shift))], [.wide]),
            ([.release(.shift), .press(shift)], []),
            ([.release(.shift)], []),
            ([.hold(.none)], []),
            ([.mouseButton(isDown: true)], [.wide]),
            ([.mouseButton(isDown: false)], []),
            ([.press(.dictation)], [])
        ]
        for (effects, sounds) in cases {
            #expect(KeySound.heard(in: effects) == sounds, "\(effects)")
        }
    }

    @Test("A tapped key, a tapped modifier and fn each click one time [control:key-feedback-once]", arguments: [
        ("a", KeySound.letter), ("modifier-1-left", .wide), ("fn", .wide), ("space", .wide)
    ])
    func eachKeyClicksOneTime(id: String, sound: KeySound) async throws {
        try await withKeys { keys in
            try keys.tap(id)
            await keys.settle()
            #expect(keys.recorder.played == [sound])
        }
    }

    @Test("A held Delete clicks for each repeat and not at the lift [control:key-feedback-repeat]")
    func repeatsClick() async throws {
        try await withKeys { keys in
            let start = CACurrentMediaTime() - 0.35
            _ = try keys.controller.began(id: 1, at: keys.center(of: "delete"), on: keys.placement, at: start)
            let deadline = ContinuousClock.now + .seconds(3)
            while keys.recorder.played.count < 3, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            let count = keys.recorder.played.count
            #expect(count >= 3)
            keys.controller.ended(id: 1, isOnKey: true, at: CACurrentMediaTime())
            await keys.settle()
            #expect(keys.recorder.played.count <= count + 1)
            #expect(await keys.keyDowns() == keys.recorder.played.count)
        }
    }

    @Test("The key goes to the Mac before its sound [control:key-feedback-order]")
    func eventGoesFirst() async throws {
        try await withKeys { keys in
            let store = keys.store
            let before = store.sendQueueGeneration
            keys.recorder.countEvents = { Int(store.sendQueueGeneration - before) }
            try keys.tap("a")
            #expect(keys.recorder.played.isEmpty)
            await keys.settle()
            #expect(keys.recorder.eventsAtFirstSound == 1)
        }
    }

    @Test("Off gives no sound, no tap and no work, and the keys still go [control:key-feedback-off]")
    func offIsSilent() async throws {
        try await withKeys { keys in
            keys.store.setKeyFeedback(.off)
            try keys.tap("a")
            await keys.settle()
            #expect(keys.recorder.played.isEmpty)
            #expect(keys.recorder.prepareCount == 0)
            #expect(await keys.keyDowns() == 1)
        }
    }

    @Test("A key that the Mac refuses does not click [control:key-feedback-blocked]", arguments: [
        nil, InputBlockReason.passwordField, .screenLocked
    ])
    func refusedKeyIsSilent(reason: InputBlockReason?) async throws {
        try await withKeys { keys in
            if let reason {
                keys.store.handleIncomingInputBlock(reason)
            } else {
                keys.store.connectionState = .connected(hostName: "Mac", displays: [], hostInputEnabled: false)
            }
            try keys.tap("a")
            await keys.settle()
            #expect(keys.recorder.played.isEmpty)
        }
    }

    @Test("A finger that slides off a modifier gives no second click [control:key-feedback-slide-off]")
    func slideOffIsSilent() async throws {
        try await withKeys { keys in
            _ = try keys.controller.began(id: 1, at: keys.center(of: "a"), on: keys.placement, at: 0)
            keys.controller.ended(id: 1, isOnKey: false, at: 0.1)
            await keys.settle()
            #expect(keys.recorder.played.isEmpty)
            #expect(await keys.keyDowns() == 0)
        }
    }

    @Test("VoiceOver activation clicks one time [control:key-feedback-assistive]")
    func activationClicks() async throws {
        try await withKeys { keys in
            let key = try #require(keys.plan.keys.first { $0.id == "a" }?.key)
            keys.controller.activate(key)
            await keys.settle()
            #expect(keys.recorder.played == [.letter])
        }
    }

    @Test("The device keeps the choice, and an unknown value gives System Click [control:key-feedback-saved]")
    func choiceReturns() throws {
        let suite = "vetro.test.key-feedback.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(KeyFeedback.load(from: defaults) == .systemClick)
        KeyFeedback.mechanical.save(to: defaults)
        #expect(KeyFeedback.load(from: defaults) == .mechanical)
        let key = try #require(defaults.persistentDomain(forName: suite)?.keys.first)
        defaults.set("later version", forKey: key)
        #expect(KeyFeedback.load(from: defaults) == .systemClick)
    }

    @Test("The system player does not touch the audio session of the Mac sound [control:key-feedback-audio-session]")
    func audioSessionStays() {
        let session = AVAudioSession.sharedInstance()
        let before = (session.category, session.mode, session.categoryOptions)
        for choice in KeyFeedback.allCases {
            SystemKeyFeedbackPlayer.shared.play(KeySound.allCases, as: choice)
        }
        #expect(session.category == before.0)
        #expect(session.mode == before.1)
        #expect(session.categoryOptions == before.2)
    }

    @Test(
        "Each own sound is short, clean at its end and below the loudest level [control:key-sound-files]",
        arguments: [
            "KeyPress", "KeyPressWide"
        ]
    )
    func soundFilesAreClean(name: String) throws {
        let url = try #require(Bundle(for: WorkspaceStore.self).url(forResource: name, withExtension: "wav"))
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        #expect(file.fileFormat.channelCount == 1)
        #expect(Double(file.length) / file.fileFormat.sampleRate < 0.06)
        let buffer = try #require(AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
        ))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        let samples = (0 ..< Int(buffer.frameLength)).map { abs(channel[$0]) }
        #expect(samples.last == 0)
        let peak = try #require(samples.max())
        #expect(peak > 0.4 && peak <= 0.51)
    }

    private func type(_ id: String) -> MacKeyboardView.Role {
        let keys = MacKeyboardView.layout(.block, layer: .base).flatMap(\.rows).flatMap(\.self)
        return keys.first { $0.id == id }?.role ?? .dictation
    }

    @MainActor
    private struct Keys {
        let store: WorkspaceStore
        let transport: GatedOrderTransport
        let controller: KeyboardTouchController
        let recorder: Recorder
        let placement = KeyboardPlacement(arrangement: .block, panels: [CGRect(x: 0, y: 0, width: 402, height: 360)])

        var plan: KeyboardPlan {
            KeyboardPlan(placement: placement, layer: .base, toolbar: .default)
        }

        func center(of id: String) throws -> CGPoint {
            let frame = try #require(plan.keys.first { $0.id == id }?.frame, "\(plan.keys.map(\.id))")
            return CGPoint(x: frame.midX, y: frame.midY)
        }

        func tap(_ id: String) throws {
            #expect(try controller.began(id: 1, at: center(of: id), on: placement, at: 0) != nil)
            controller.ended(id: 1, isOnKey: true, at: 0.1)
        }

        func settle() async {
            await store.sendQueueTail?.value
            for _ in 0 ..< 5 {
                await Task.yield()
            }
        }

        func keyDowns() async -> Int {
            await store.sendQueueTail?.value
            return await transport.sentInputEvents
                .count { if case .key(_, isDown: true, _, _) = $0 { true } else { false } }
        }
    }

    private func withKeys(_ body: @MainActor (Keys) async throws -> Void) async throws {
        let suite = "vetro.test.key-feedback.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults)
        let recorder = Recorder()
        try await body(Keys(
            store: fixture.store,
            transport: fixture.transport,
            controller: KeyboardTouchController(store: fixture.store, feedback: recorder),
            recorder: recorder
        ))
        await fixture.store.disconnect(reason: "test complete")
    }
}
