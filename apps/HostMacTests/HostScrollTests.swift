import ApplicationServices
import CoreProtocol
import InputEngine
import NetworkAdapters
import Testing
@testable import AccessibilityReader
@testable import VetroHost

private let scrollSteps: [(delta: Float, phase: ScrollGesturePhase)] = [
    (4, .active(.began)), (6, .active(.changed)), (0, .active(.ended)), (3, .momentum(.began))
]

@Suite("A Scroll That Arrives at the Mac", .timeLimit(.minutes(1)))
@MainActor
struct HostScrollTests {
    @Test("A map gets the phases of a scroll, and a list gets only its steps [control:host-scroll-wire]", arguments: [
        (["AXImage", "AXGroup", "AXWindow"], [Float(4), 6, 0, 3], scrollSteps.map(\.phase)),
        (["AXRow", "AXScrollArea", "AXWindow"], [4, 6, 3], [.none, .none, .none])
    ])
    func scrollFollowsThePlace(roles: [String], deltas: [Float], phases: [ScrollGesturePhase]) async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(scrollPlacePort: FakePlace(roles: roles))
        )
        defer { Task { await harness.stop() } }
        let surface = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        for step in scrollSteps {
            let event = InputEvent.scroll(deltaX: 0, deltaY: step.delta, isPrecise: true, phase: step.phase)
            let input = try SurfaceInput(surfaceRevision: surface, event: event).encode()
            try await harness.client.sendFrame(WireFrame(channel: .input, payload: input))
        }
        while scrolls(of: harness).count < deltas.count {
            await Task.yield()
        }
        #expect(scrolls(of: harness).map { Float($0.deltaY) } == deltas)
        #expect(scrolls(of: harness).map(\.phase) == phases)
    }

    private func scrolls(of harness: BiometricUnlockTestHarness) -> [ScrollInjection] {
        harness.injector.recordedActions().compactMap { if case let .scroll(scroll) = $0 { scroll } else { nil } }
    }
}

private struct FakePlace: ScrollPlacePort {
    let roles: [String]

    func element(at _: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement? {
        AccessibilityElement(AXUIElementCreateApplication(9000))
    }

    func role(of element: AccessibilityElement) throws(AccessibilityFailure) -> PointRole {
        var processID: pid_t = 0
        AXUIElementGetPid(element.reference, &processID)
        let level = Int(processID) - 9000
        guard roles.indices.contains(level) else {
            throw .gone
        }
        let parent = level + 1 < roles.count
            ? AccessibilityElement(AXUIElementCreateApplication(processID + 1)) : nil
        return PointRole(role: roles[level], parent: parent)
    }
}
