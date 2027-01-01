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

extension ClientBiometricUnlockTests {
    @Test(
        "While the Mac takes no click, the step for the finger waits and the reason shows [control:ask-finger-blocked]",
        arguments: RefusedClick.allCases
    )
    func refusedClickKeepsTheStep(cause: RefusedClick) async throws {
        let phone = try await askPhone()
        let store = phone.store
        let id = try await phone.start("press Delete")
        try await phone.receive(id, .ended(.forYourFinger(.sample("Delete"), isFoundByAI: false)))
        #expect(store.shownKinds == [.fingerStep])

        try await phone.transport.enqueueControl(cause.start)
        try await waitForClientCondition(label: "the block") { store.blockOfThePointer == cause.reason }
        store.showInputBlockNotice()
        #expect(store.shownKinds == (cause == .passwordField ? [.passwordField] : []))
        #expect(store.blockedPanel?.reason == (cause == .passwordField ? nil : cause.reason))
        #expect(store.askTargets.isEmpty)
        store.closeFingerStep(after: [.pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5)])

        try await phone.transport.enqueueControl(cause.end)
        try await waitForClientCondition(label: "the input") { store.blockOfThePointer == nil }
        #expect(store.shownKinds == [.fingerStep])
        #expect(store.askTargets.map(\.name) == ["Delete"])
        await store.disconnect(reason: "test complete")
    }
}

enum RefusedClick: CaseIterable {
    case viewOnly
    case screenLocked
    case passwordField

    var reason: InputBlockReason {
        switch self {
        case .viewOnly: .viewOnly
        case .screenLocked: .screenLocked
        case .passwordField: .passwordField
        }
    }

    var start: ControlMessage {
        self == .viewOnly ? .setInputEnabled(false) : .inputBlock(reason)
    }

    var end: ControlMessage {
        self == .viewOnly ? .setInputEnabled(true) : .inputBlock(nil)
    }
}
