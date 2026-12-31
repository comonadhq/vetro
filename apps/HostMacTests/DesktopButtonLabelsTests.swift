import AskEngine
import CoreGraphics
import Synchronization
import Testing
@testable import VetroHost

extension DesktopAskTests {
    enum LabelScenario: CaseIterable { case unique, duplicate, off, denied, hidden, lostFocus, named }

    @Test("Button images can provide a local hint but never permission to press", arguments: LabelScenario.allCases)
    func imageHint(_ sample: LabelScenario) async throws {
        let label = FakePart.button("").placed(x: 50, y: 40)
        var items = [label]
        if sample == .duplicate { items.append(.button("").placed(x: 200, y: 40)) }
        if sample == .named { items.append(.button("Preview").placed(x: 200, y: 40)) }
        windows.show([.window("Letter", items)])
        if sample == .hidden { windows.cover() }
        let reads = LabelReads()
        let boxes = items.compactMap(\.frame)
        let reader = DesktopButtonLabels { [power] name, box, _, allowed in
            #expect(name == "Preview" && allowed())
            #expect(boxes.contains(box))
            reads.count.withLock { $0 += 1 }
            if sample == .lostFocus { power.setScreenLocked(true) }
            return .match
        }
        let mac = try makeMac(labels: reader, screenGranted: sample != .denied)
        mac.turnAsk(true)
        mac.readAskButtonLabels(sample != .off)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Preview"
        await desktop.find(on: mac)
        if sample == .unique {
            let frame = try #require(label.frame)
            #expect(desktop.phase == .label("Preview", frame))
            await desktop.approve(on: mac)
            mac.readAskButtonLabels(false)
            #expect(desktop.phase == .ended(.stopped))
        } else if case .label = desktop.phase {
            Issue.record("An unverified label was shown")
        }
        let count = reads.count.withLock { $0 }
        switch sample {
        case .unique, .lostFocus: #expect(count == 1)
        case .duplicate: #expect(count == 2)
        default: #expect(count == 0)
        }
        #expect(windows.pressed.isEmpty)
    }

    @Test("A refused picture ends the look at the buttons and names the reason [control:host-ask-label-refusal]")
    func refusedLabelPicture() async throws {
        windows.show([.window("Letter", [50, 150, 250].map { FakePart.button("").placed(x: $0, y: 40) })])
        let reads = LabelReads()
        let mac = try makeMac(labels: DesktopButtonLabels { _, _, _, _ in
            reads.count.withLock { $0 += 1 }
            return .noPicture
        })
        mac.turnAsk(true)
        mac.readAskButtonLabels(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(reads.count.withLock { $0 } == 1)
        #expect(desktop.phase == .ended(.nothingFound))
        #expect(desktop.talk.notice == .noPicture)

        let lines: [(HostScreenAccess, [String])] = [
            (.switchOff(.asked), ["Screen & System Audio Recording"]),
            (.switchOn, ["no picture of this window"]),
            (.works(.sample), ["can see the screen now"]),
            (.refused, ["got no Allow", "Ask Again"])
        ]
        for (access, words) in lines {
            mac.sharing.screen = access
            let text = try visibleText(
                of: DesktopTalkView(mac: mac, desktop: desktop).frame(width: 420).padding(14),
                expecting: words
            )
            #expect(text.showsAll, "\(text)")
        }
        desktop.reset()
        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(reads.count.withLock { $0 } == 1)
        #expect(desktop.talk.notice == .noPicture)
    }

    @Test("The notice of a refused picture ends with the next request [control:host-ask-label-again]", arguments: [
        DesktopAsk.Mode.review, .show
    ])
    func nextRequestEndsTheNotice(mode: DesktopAsk.Mode) async throws {
        windows.show([.window("Letter", [.button("").placed(x: 50, y: 40)])])
        let reading = Mutex(DesktopLabelReading.noPicture)
        let mac = try makeMac(labels: DesktopButtonLabels { _, _, _, _ in reading.withLock { $0 } })
        mac.turnAsk(true)
        mac.readAskButtonLabels(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.mode = mode
        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(desktop.talk.notice == .noPicture)

        mac.sharing.screen = .works(.sample)
        reading.withLock { $0 = .noMatch }
        desktop.edit(on: mac)
        #expect(desktop.talk.notice == nil)
        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(desktop.phase == .ended(.nothingFound))
        #expect(desktop.talk.notice == nil)
    }

    @Test("A model with no answer does not hide a refused picture [control:host-ask-label-model]", arguments: [
        "Preview", "Next Page"
    ])
    func refusedLabelPictureWithAModel(words: String) async throws {
        windows.show([.window("Letter", [.button("").placed(x: 50, y: 40)])])
        let mac = try makeMac(
            model: words == "Preview" ? SilentModel(state: .notReady) : SilentModel(state: .ready),
            labels: DesktopButtonLabels { _, _, _, _ in .noPicture }
        )
        mac.turnAsk(true)
        mac.readAskButtonLabels(true)
        mac.ask.services.assistant.select(.builtIn)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = words
        await desktop.find(on: mac)
        guard case .ended = desktop.phase else {
            Issue.record("\(desktop.phase)")
            return
        }
        #expect(desktop.talk.notice == .noPicture, "\(desktop.phase)")
    }
}

private struct SilentModel: AskModel {
    let state: AskModelState

    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? {
        nil
    }
}

private final class LabelReads: Sendable {
    let count = Mutex(0)
}
