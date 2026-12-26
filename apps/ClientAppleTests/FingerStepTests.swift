import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

extension MacSwitchTests {
    @Test("A step for the finger ends with its Session and never shows on another Mac [control:ask-finger-session]")
    func fingerStepEndsWithItsSession() async throws {
        let transports = [GatedOrderTransport(pauseFirstInput: false), GatedOrderTransport(pauseFirstInput: false)]
        try await withTwoMacs(transports) { rig in
            let store = rig.store
            try await waitForClientCondition(label: "the first picture") { store.readyInputSurfaceRevision != nil }
            let first = try #require(store.displayFocusState.activeOutcome?.surfaceRevision)
            store.ask.id = UUID()
            store.ask.state = try .ended(.forYourFinger(.sample("Delete"), isFoundByAI: false))
            store.ask.pictureRevision = first
            #expect(store.askTargets.map(\.name) == ["Delete"])

            await store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            try await waitForClientCondition(label: "the second picture") { store.readyInputSurfaceRevision != nil }

            #expect(store.displayFocusState.activeOutcome?.surfaceRevision == first)
            #expect(store.visibleAsk == nil)
            #expect(store.askTargets.isEmpty)
        }
    }
}
