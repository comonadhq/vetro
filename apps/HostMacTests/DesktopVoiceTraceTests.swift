import Testing
@testable import VetroHost

struct DesktopVoiceTraceTests {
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
