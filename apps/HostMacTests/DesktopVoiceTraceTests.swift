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
}
