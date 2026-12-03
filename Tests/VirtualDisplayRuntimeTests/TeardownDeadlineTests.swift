#if os(macOS)
    import Foundation
    import Testing
    @testable import VirtualDisplayRuntime

    @Suite("TeardownDeadline Cancellation Race Regression")
    struct TeardownDeadlineTests {
        @Test("Completed tasks never produce false timeouts when the timer task cancels")
        func completedTasksNeverProduceFalseTimeouts() async {
            var falseTimeouts = 0
            for iteration in 0 ..< 10000 {
                let task = Task { iteration }
                let result = await TeardownDeadline.wait(
                    for: task,
                    until: ContinuousClock.now + .seconds(5)
                )
                if result != iteration {
                    falseTimeouts += 1
                }
            }
            #expect(falseTimeouts == 0)
        }
    }
#endif
