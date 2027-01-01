import CoreProtocol
import Testing
@testable import VetroClient

@Suite("The reason of a function that cannot work")
struct FunctionBlockTests {
    private static let session = FunctionFacts(isConnected: true, connectedMacKey: "studio")
    private static let viewOnly = facts { ($0.isInputOpen, $0.macBlock) = (false, .viewOnly) }
    private static let locked = facts { $0.macBlock = .screenLocked }
    private static let stopped = facts { $0.macBlock = .sharingStopped }
    private static let password = facts { $0.macBlock = .passwordField }

    @Test("A tool of the Session has its exact reason [control:tool-blocks]", arguments: [
        BlockCase(.lockMac, FunctionFacts(), .needsSession),
        BlockCase(.lockMac, session, nil),
        BlockCase(.lockMac, viewOnly, .macRefuses(.viewOnly)),
        BlockCase(.lockMac, locked, .macRefuses(.screenLocked, lockedMac: .unlockHere)),
        BlockCase(
            .lockMac,
            noUnlock(.turnOnRemoteUnlock),
            .macRefuses(.screenLocked, lockedMac: .turnOnRemoteUnlock)
        ),
        BlockCase(.sendFile, viewOnly, .macRefuses(.viewOnly)),
        BlockCase(.sendFile, locked, .macRefuses(.screenLocked)),
        BlockCase(.sendPhotos, locked, .macRefuses(.screenLocked)),
        BlockCase(.sendClipboard, locked, .macRefuses(.screenLocked)),
        BlockCase(.sendClipboard, viewOnly, .macRefuses(.viewOnly)),
        BlockCase(.sendFile, facts { ($0.hasPlan, $0.isInputOpen) = (false, false) }, .needsPlan),
        BlockCase(.sendFile, facts { $0.isSendingFile = true }, .fileIsOnItsWay),
        BlockCase(.sendFile, facts { $0.isSendingImage = true }, .imageIsOnItsWay),
        BlockCase(.freeUpSpace, password, nil),
        BlockCase(.freeUpSpace, locked, .macRefuses(.screenLocked)),
        BlockCase(.removeApp, locked, .macRefuses(.screenLocked)),
        BlockCase(
            .freeUpSpace,
            facts { ($0.isInputOpen, $0.macBlock) = (false, .screenLocked) },
            .macRefuses(.viewOnly)
        ),
        BlockCase(
            .freeUpSpace,
            facts { ($0.isInputOpen, $0.macBlock) = (false, .accessibilityMissing) },
            .macRefuses(.accessibilityMissing)
        ),
        BlockCase(.macAppUpdate, facts { $0.isMacUpdateKnown = false }, .olderMacApp),
        BlockCase(.macAppUpdate, viewOnly, .macRefuses(.viewOnly)),
        BlockCase(.macSound, viewOnly, nil),
        BlockCase(.dictation, password, .macRefuses(.passwordField)),
        BlockCase(.dictation, locked, .macRefuses(.screenLocked, lockedMac: .unlockHere)),
        BlockCase(.splitView, facts { $0.canSplit = false }, .noRoomToSplit),
        BlockCase(.splitView, FunctionFacts(canSplit: false), .needsSession),
        BlockCase(.gamepad, session, nil),
        BlockCase(.gamepad, viewOnly, .macRefuses(.viewOnly)),
        BlockCase(.gamepad, facts { $0.isGamepadKnown = false }, .olderMacApp),
        BlockCase(.pencil, session, .onlyOnIPad),
        BlockCase(.pencil, FunctionFacts(), .onlyOnIPad),
        BlockCase(.pencil, facts { $0.isIPhone = false }, nil),
        BlockCase(.pencil, facts { ($0.isIPhone, $0.isPencilKnown) = (false, false) }, .olderMacApp),
        BlockCase(.simulatorFingers, viewOnly, .macRefuses(.viewOnly)),
        BlockCase(.simulatorFingers, facts { $0.simulator = nil }, .olderMacApp),
        BlockCase(.simulatorFingers, facts { $0.simulator = .notInFront }, .simulatorNotInFront),
        BlockCase(.simulatorFingers, facts { $0.simulator = .needsNewerXcode }, .needsNewerXcode),
        BlockCase(.simulatorFingers, session, nil)
    ])
    private func toolHasItsExactReason(row: BlockCase) {
        #expect(row.function.block(row.facts) == row.block)
    }

    @Test("Each tool in Windows has its exact reason [control:display-blocks]", arguments: [
        BlockCase(.vetroDisplay, stopped, .macRefuses(.sharingStopped)),
        BlockCase(.vetroDisplay, locked, nil),
        BlockCase(.vetroDisplay, facts { $0.textSizes = .none }, nil),
        BlockCase(
            .vetroDisplay,
            facts { ($0.textSizes, $0.macBlock) = (.none, .screenLocked) },
            .macRefuses(.screenLocked)
        ),
        BlockCase(.vetroDisplay, facts { ($0.textSizes, $0.canBringWindows) = (.none, false) }, .olderMacApp),
        BlockCase(.vetroDisplay, facts { $0.canBringWindows = false }, nil),
        BlockCase(.arrangeWindows, stopped, .macRefuses(.sharingStopped)),
        BlockCase(.arrangeWindows, locked, .macRefuses(.screenLocked)),
        BlockCase(.arrangeWindows, viewOnly, nil),
        BlockCase(.textSize, stopped, .macRefuses(.sharingStopped)),
        BlockCase(.textSize, locked, .macRefuses(.screenLocked, lockedMac: .unlockHere)),
        BlockCase(.textSize, noUnlock(.needsIPhone), .macRefuses(.screenLocked, lockedMac: .needsIPhone)),
        BlockCase(.textSize, facts { $0.textSizes = .none }, .noVetroDisplay),
        BlockCase(.textSize, facts { $0.textSizes = .notShown }, .vetroDisplayNotShown),
        BlockCase(.textSize, facts { $0.textSizes = .one }, .oneTextSize),
        BlockCase(.textSize, session, nil),
        BlockCase(.onlyThisDisplay, session, nil),
        BlockCase(.onlyThisDisplay, viewOnly, .macRefuses(.viewOnly)),
        BlockCase(.onlyThisDisplay, facts { ($0.isInputOpen, $0.isOnlyThisDisplayOn) = (false, true) }, nil),
        BlockCase(.onlyThisDisplay, stopped, .macRefuses(.sharingStopped)),
        BlockCase(.onlyThisDisplay, facts { $0.textSizes = .none }, .noVetroDisplay),
        BlockCase(.onlyThisDisplay, facts { $0.textSizes = .notShown }, nil),
        BlockCase(.blackScreens, session, nil),
        BlockCase(.blackScreens, locked, nil),
        BlockCase(.blackScreens, viewOnly, .macRefuses(.viewOnly)),
        BlockCase(.blackScreens, facts { ($0.isInputOpen, $0.areMacScreensBlack) = (false, true) }, nil),
        BlockCase(.blackScreens, stopped, .macRefuses(.sharingStopped))
    ])
    private func displayHasItsExactReason(row: BlockCase) {
        #expect(row.function.block(row.facts) == row.block)
    }

    @Test("Unlock Mac names the first cause that a person can change [control:unlock-blocks]", arguments: [
        BlockCase(.unlockMac, session, .macIsUnlocked),
        BlockCase(.unlockMac, locked, nil),
        BlockCase(.unlockMac, noUnlock(.turnOnRemoteUnlock), .unlockIsOff(.turnOnRemoteUnlock)),
        BlockCase(.unlockMac, noUnlock(.finishRemoteUnlock), .unlockIsOff(.finishRemoteUnlock)),
        BlockCase(.unlockMac, facts { ($0.macBlock, $0.isUnlockKnown) = (.screenLocked, false) }, .olderMacApp),
        BlockCase(
            .unlockMac,
            facts { ($0.macBlock, $0.isInputOpen) = (.screenLocked, false) },
            .macRefuses(.viewOnly)
        ),
        BlockCase(.unlockMac, facts { $0.isIPhone = false }, .onlyOnIPhone),
        BlockCase(.unlockMac, FunctionFacts(isIPhone: false), .onlyOnIPhone)
    ])
    private func unlockHasItsExactReason(row: BlockCase) {
        #expect(row.function.block(row.facts) == row.block)
    }

    @Test("A function of this device has its exact reason [control:device-blocks]", arguments: [
        BlockCase(.pairing, session, .needsNoSession),
        BlockCase(.pairing, FunctionFacts(), nil),
        BlockCase(.deviceGroupOfMac, FunctionFacts(hasGroups: false), .noGroups),
        BlockCase(.appLock, FunctionFacts(canUseBiometry: false), .noBiometry),
        BlockCase(.restorePurchases, FunctionFacts(hasFullPlan: true), .hasFullPlan),
        BlockCase(.restorePurchases, FunctionFacts(), nil),
        BlockCase(.deviceKeyboard, session, nil),
        BlockCase(.deviceKeyboard, password, .macRefuses(.passwordField)),
        BlockCase(.deviceKeyboard, stopped, .macRefuses(.sharingStopped)),
        BlockCase(
            .deviceKeyboard,
            facts { ($0.macBlock, $0.hasHardwareKeyboard) = (.screenLocked, true) },
            .macRefuses(.screenLocked)
        ),
        BlockCase(.deviceKeyboard, facts { $0.isDeviceKeyboardKnown = false }, .olderMacApp),
        BlockCase(.deviceKeyboard, facts { $0.hasHardwareKeyboard = true }, .hardwareKeyboardIsOn)
    ])
    private func deviceFunctionHasItsExactReason(row: BlockCase) {
        #expect(row.function.block(row.facts) == row.block)
    }

    @Test("Wake Mac names the reason of its own Mac [control:wake-blocks]")
    func wakeHasTheReasonOfItsMac() {
        let studio = Self.mac(key: "studio", wake: ["00:11:22:33:44:55"])
        let laptop = Self.mac(key: "laptop", wake: [])
        #expect(VetroFunction.wakeMac.block(Self.session, mac: studio) == .macIsAwake)
        #expect(VetroFunction.wakeMac.block(FunctionFacts(), mac: studio) == nil)
        #expect(VetroFunction.wakeMac.block(Self.session, mac: laptop) == .noWakeAddress)
    }

    private static func noUnlock(_ step: LockedMacStep) -> FunctionFacts {
        facts { ($0.macBlock, $0.isUnlockOn, $0.lockedMacStep) = (.screenLocked, false, step) }
    }

    private static func facts(_ change: (inout FunctionFacts) -> Void) -> FunctionFacts {
        var next = session
        change(&next)
        return next
    }

    private static func mac(key: String, wake: [String]) -> PairedHostRecord {
        PairedHostRecord(
            hostName: key,
            publicKeyHex: key,
            endpoints: [],
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil,
            wakeMACAddresses: wake
        )
    }
}

private struct BlockCase: Sendable, CustomTestStringConvertible {
    let function: VetroFunction
    let facts: FunctionFacts
    let block: FunctionBlock?

    init(_ function: VetroFunction, _ facts: FunctionFacts, _ block: FunctionBlock?) {
        self.function = function
        self.facts = facts
        self.block = block
    }

    var testDescription: String {
        "\(function.id) \(block.map { "\($0)" } ?? "works")"
    }
}
