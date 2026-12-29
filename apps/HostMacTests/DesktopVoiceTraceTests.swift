import AppKit
import SwiftUI
import Testing
@testable import VetroHost

struct DesktopVoiceTraceTests {
    @MainActor
    @Test("Only an approved step keeps its copper edge while the Mac acts")
    func confirming() {
        let desk = DesktopAsk()
        desk.phase = .acting
        #expect(desk.voiceEdge(hoveringApproval: true) == .unlit)
        desk.beginApprovedStep()
        #expect(desk.voiceEdge(hoveringApproval: false) == .approval)
        desk.phase = .idle
        desk.phase = .acting
        #expect(desk.voiceEdge(hoveringApproval: false) == .unlit)
    }

    @Test("Only recent levels contribute to the microphone trace and silence settles flat")
    func history() {
        var trace = DesktopVoiceTrace()
        #expect(trace.samples == Array(repeating: 0, count: 24))
        trace.append(0.4)
        trace.append(1.3)
        trace.append(.nan)
        #expect(Array(trace.samples.suffix(3)) == [0.4, 1, 0])
        for _ in 0 ..< 24 { trace.append(0) }
        #expect(trace == DesktopVoiceTrace())
    }

    @MainActor
    @Test("The listening indicator draws 24 strokes in its slot and a flat trace at rest")
    func meter() throws {
        let silence = try pixels(of: DesktopVoiceTrace())
        var speech = DesktopVoiceTrace()
        for level in [0.0, 0.22, 0.47, 0.9, 0.68, 0.29, 0.14, 0.0] {
            for fraction in [0.7, 1.0, 0.8] { speech.append(level * fraction) }
        }
        let speaking = try pixels(of: speech)
        #expect(strokes(in: silence, row: 44) == 24)
        #expect(strokes(in: silence, row: 24) == 0)
        #expect(strokes(in: speaking, row: 44) == 24)
        #expect(strokes(in: speaking, row: 24) > 0)
        guard let path = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let output = URL(filePath: path, directoryHint: .isDirectory)
        for (name, image) in [("silence", silence), ("speech", speaking)] {
            let png = try #require(image.representation(using: .png, properties: [:]))
            try png.write(to: output.appending(path: "meter-\(name).png"))
        }
    }

    @MainActor
    private func pixels(of trace: DesktopVoiceTrace) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(
            content: VoiceBars(trace: trace).foregroundStyle(KitTint.blue.color)
                .frame(width: 76, height: 22)
        )
        renderer.scale = 4
        return try NSBitmapImageRep(cgImage: #require(renderer.cgImage))
    }

    private func strokes(in image: NSBitmapImageRep, row: Int) -> Int {
        var count = 0
        var drawing = false
        for x in 0 ..< image.pixelsWide {
            let ink = (image.colorAt(x: x, y: row)?.alphaComponent ?? 0) > 0.5
            if ink, !drawing { count += 1 }
            drawing = ink
        }
        return count
    }
}
