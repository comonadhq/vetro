import Testing
@testable import VetroClient

@Suite("A tap and a hold on the microphone")
struct MicrophoneHoldTests {
    @Test("Each touch in each phase has one next step [control:voice-touch-steps]")
    func eachTouchHasOneStep() {
        for phase in AskDraft.Phase.allCases {
            for isAsking in [false, true] {
                for isHeld in [false, true] {
                    var hold = MicrophoneHold(isHeld: isHeld)
                    let isIdle = phase == .idle
                    #expect(hold.take(.tap, phase: phase, isAsking: isAsking) == (isIdle ? .start : .finish))
                    #expect(hold.isHeld == (isIdle ? false : isHeld))
                    hold = MicrophoneHold(isHeld: isHeld)
                    #expect(hold.take(.hold, phase: phase, isAsking: isAsking) == (isIdle ? .start : .finish))
                    #expect(hold.isHeld == (isIdle ? true : isHeld))
                    hold = MicrophoneHold(isHeld: isHeld)
                    let lift = hold.take(.lift, phase: phase, isAsking: isAsking)
                    switch (phase, isHeld) {
                    case (.listening, true): #expect(lift == .finish && hold.isHeld)
                    case (.preparing, true): #expect(lift == (isAsking ? .goOn : .giveUp) && !hold.isHeld)
                    default: #expect(lift == .goOn && hold.isHeld == isHeld)
                    }
                    hold = MicrophoneHold(isHeld: isHeld)
                    let lost = hold.take(.lost, phase: phase, isAsking: isAsking)
                    #expect(!hold.isHeld || phase == .idle || phase == .finishing)
                    #expect(lost == (phase == .listening && isHeld ? .finish : lift))
                }
            }
        }
    }
}
