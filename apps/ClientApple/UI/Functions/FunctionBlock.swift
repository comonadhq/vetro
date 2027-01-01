import CoreProtocol
import Foundation

enum FunctionBlock: Equatable, Sendable {
    case needsSession
    case needsNoSession
    case needsPlan
    case macRefuses(InputBlockReason, lockedMac: LockedMacStep = .unlockHere)
    case olderMacApp
    case macIsAwake
    case noCloudAccount
    case noWakeAddress
    case noGroups
    case noVetroDisplay
    case vetroDisplayNotShown
    case oneTextSize
    case noBiometry
    case macIsUnlocked
    case onlyOnIPhone
    case unlockIsOff(LockedMacStep)
    case noRoomToSplit
    case fileIsOnItsWay
    case imageIsOnItsWay
    case hasFullPlan
    case hardwareKeyboardIsOn
    case macDoesNotAnswer
    case simulatorNotInFront
    case needsNewerXcode
    case onlyOnIPad

    var reason: LocalizedStringResource {
        switch self {
        case .needsSession: "This works only during a Session."
        case .needsNoSession: "This works only on the first screen."
        case .needsPlan: "Vetro needs a plan for this."
        case let .macRefuses(reason, _): reason.title
        case .olderMacApp: "Vetro on the Mac is too old for this."
        case .macIsAwake: "This Mac is awake."
        case .noCloudAccount: "This device is not signed in to iCloud."
        case .noWakeAddress: "This device does not know how to wake this Mac yet."
        case .noGroups: "There is no group yet."
        case .noVetroDisplay: "This works only with Fit to \(ThisDevice.name)."
        case .vetroDisplayNotShown: "The screen does not show Vetro Display now."
        case .oneTextSize: "This screen shape has one text size."
        case .noBiometry: "Face ID or Touch ID is not ready on this device."
        case .macIsUnlocked: "The Mac is not locked."
        case .onlyOnIPhone: "This works only on iPhone."
        case .unlockIsOff: "This Mac does not let your phone unlock it."
        case .noRoomToSplit: "The screen is too low for this."
        case .fileIsOnItsWay: "Another file is on its way."
        case .imageIsOnItsWay: "A copied image is on its way."
        case .hasFullPlan: "You already have the full plan."
        case .hardwareKeyboardIsOn: "A hardware keyboard is connected."
        case .macDoesNotAnswer: "This Mac does not answer now."
        case .simulatorNotInFront: "The iPhone Simulator is not in front on the Mac."
        case .needsNewerXcode: "This version of Xcode does not take two fingers."
        case .onlyOnIPad: "This works only on iPad."
        }
    }

    var nextStep: LocalizedStringResource {
        switch self {
        case .needsSession: "Tap a Mac on the first screen."
        case .needsNoSession: "Tap the V button, then End Session."
        case .needsPlan: "Open Settings, then Plan."
        case let .macRefuses(reason, lockedMac): reason.nextStep(lockedMac: lockedMac)
        case .olderMacApp: "Update Vetro on the Mac."
        case .macIsAwake: "Use it when the Mac sleeps."
        case .noCloudAccount: "Sign in with the Apple Account of the Mac."
        case .noWakeAddress: "Connect to it one time on the same network."
        case .noGroups: "Add a group in Settings, Device Groups."
        case .noVetroDisplay: "Turn on Fit to \(ThisDevice.name) first."
        case .vetroDisplayNotShown: "Choose Vetro Display under Displays."
        case .oneTextSize: "Turn the device to get more sizes."
        case .noBiometry: "Turn it on in the Settings app."
        case .macIsUnlocked: "Use it when the Mac is locked."
        case .onlyOnIPhone: "Unlock it on the Mac to continue."
        case let .unlockIsOff(step): step.sentence
        case .noRoomToSplit: "Turn the device upright."
        case .fileIsOnItsWay: "Wait for it, or cancel it in This Mac."
        case .imageIsOnItsWay: "Wait until the Mac has it."
        case .hasFullPlan: "Open Settings, then Plan, to see it."
        case .hardwareKeyboardIsOn: "Disconnect it to use this keyboard."
        case .macDoesNotAnswer: "Open This Mac to see the reason."
        case .simulatorNotInFront: "Open it on the Mac first."
        case .needsNewerXcode: "Update Xcode on the Mac to 27.3 or later."
        case .onlyOnIPad: "Use an iPad with Apple Pencil."
        }
    }
}

extension FunctionBlock {
    static func notes(on functions: [VetroFunction], facts: FunctionFacts) -> [String] {
        let blocked = functions.compactMap { function in function.block(facts).map { (block: $0, function: function) } }
        let blocks = blocked.map(\.block).reduce(into: [Self]()) { blocks, block in
            if !blocks.contains(block) {
                blocks.append(block)
            }
        }
        return blocks.map { block in
            let titles = blocked.filter { $0.block == block }.map { String(localized: $0.function.title) }
            let names = titles.count > 2 ? nil : "\(titles.formatted(.list(type: .and))):"
            return [names, block.text].compactMap(\.self).joined(separator: " ")
        }
    }

    var text: String {
        [reason, nextStep].map { String(localized: $0) }.joined(separator: " ")
    }
}

struct FunctionNeed: Sendable {
    let block: @Sendable (FunctionFacts, PairedHostRecord?) -> FunctionBlock?

    static let nothing = Self { _, _ in nil }
    static let control = Self { facts, _ in facts.controlBlock }
    static let typing = Self { facts, _ in facts.controlBlock ?? facts.macBlock.map(facts.refusal) }
    static let deviceKeyboard = Self { facts, mac in
        typing.block(facts, mac) ?? facts.deviceKeyboardBlock
    }

    static let roomToSplit = Self { facts, _ in facts.canSplit ? nil : .noRoomToSplit }
    static let openMac = Self { facts, _ in facts.controlBlock ?? facts.pictureBlock(for: [.screenLocked]) }
    static let noOtherFile = Self { facts, mac in openMac.block(facts, mac) ?? facts.transferBlock }
    static let sharing = Self { facts, _ in facts.controlBlock ?? facts.pictureBlock(for: [.sharingStopped]) }
    static let fittedWindow = Self { facts, mac in
        guard facts.textSizes == .none else {
            return sharing.block(facts, mac)
        }
        guard facts.canBringWindows else {
            return .olderMacApp
        }
        return sharing.block(facts, mac) ?? facts.pictureBlock(for: [.screenLocked])
    }

    static let textSizes = Self { facts, _ in
        facts.controlBlock ?? facts.pictureBlock(for: [.sharingStopped, .screenLocked]) ?? facts.textSizes.block
    }

    static let shownVetroDisplay = Self { facts, _ in
        guard !facts.isOnlyThisDisplayOn else {
            return nil
        }
        return sharing.block(facts, nil) ?? (facts.textSizes == .none ? .noVetroDisplay : nil)
    }

    static let blackScreens = Self { facts, _ in
        facts.areMacScreensBlack ? nil : sharing.block(facts, nil)
    }

    static let windowNames = Self { facts, _ in
        facts.pictureBlock(for: [.screenLocked, .sharingStopped, .screenRecordingMissing])
    }

    static let alerts = Self { facts, _ in facts.alertBlock }
    static let following = Self { facts, _ in
        facts.isFollowKnown ? facts.controlBlock ?? facts.macBlock.map(facts.refusal) : .olderMacApp
    }

    static let unlockedMac = Self { facts, _ in facts.pictureBlock(for: [.screenLocked]) ?? facts.controlBlock }
    static let lockedMac = Self { facts, _ in facts.unlockBlock }
    static let macUpdate = Self { facts, _ in facts.isMacUpdateKnown ? facts.controlBlock : .olderMacApp }
    static let pencil = Self { facts, _ in
        facts.isPencilKnown ? facts.controlBlock : .olderMacApp
    }

    static let gamepad = Self { facts, _ in
        facts.isGamepadKnown ? facts.controlBlock : .olderMacApp
    }

    static let simulator = Self { facts, _ in
        switch facts.simulator {
        case nil: .olderMacApp
        case .notInFront: .simulatorNotInFront
        case .needsNewerXcode: .needsNewerXcode
        case .ready: facts.controlBlock
        }
    }

    static let wake = Self { facts, mac in mac.flatMap(facts.wakeBlock) }
    static let group = Self { facts, _ in facts.hasGroups ? nil : .noGroups }
    static let biometry = Self { facts, _ in facts.canUseBiometry ? nil : .noBiometry }
    static let answer = Self { facts, mac in
        mac.map { facts.silentMacs.contains($0.publicKeyHex) } == true ? .macDoesNotAnswer : nil
    }

    static let purchase = Self { facts, _ in facts.hasFullPlan ? .hasFullPlan : nil }
}

enum MacTextSizes: Equatable, Sendable {
    case none
    case notShown
    case one
    case many

    fileprivate var block: FunctionBlock? {
        switch self {
        case .none: .noVetroDisplay
        case .notShown: .vetroDisplayNotShown
        case .one: .oneTextSize
        case .many: nil
        }
    }
}

struct FunctionFacts: Equatable, Sendable {
    var isConnected = false
    var hasPlan = true
    var isInputOpen = true
    var macBlock: InputBlockReason?
    var lockedMacStep = LockedMacStep.unlockHere
    var isMacUpdateKnown = true
    var isDeviceKeyboardKnown = true
    var hasHardwareKeyboard = false
    var isFollowKnown = true
    var canWake = true
    var hasAlerts = true
    var alertBlock: FunctionBlock?
    var hasGroups = true
    var textSizes = MacTextSizes.many
    var canBringWindows = true
    var isOnlyThisDisplayOffered = true
    var isOnlyThisDisplayOn = false
    var isBlackScreensOffered = true
    var areMacScreensBlack = false
    var canUseBiometry = true
    var isIPhone = true
    var isUnlockKnown = true
    var isUnlockOn = true
    var canSplit = true
    var isSendingFile = false
    var isSendingImage = false
    var hasFullPlan = false
    var simulator: SimulatorState? = .ready
    var isPencilKnown = true
    var isGamepadKnown = true
    var connectedMacKey: String?
    var silentMacs: Set<String> = []
}

extension VetroFunction {
    func block(_ facts: FunctionFacts, mac: PairedHostRecord? = nil) -> FunctionBlock? {
        if self == .unlockMac, !facts.isIPhone {
            return .onlyOnIPhone
        }
        if self == .pencil, facts.isIPhone {
            return .onlyOnIPad
        }
        if facts.isConnected, place == .firstScreen {
            return .needsNoSession
        }
        if !facts.isConnected, place.needsSession {
            return mac == nil ? .needsSession : facts.hasPlan ? nil : .needsPlan
        }
        return need.block(facts, mac)
    }
}

private extension FunctionFacts {
    var transferBlock: FunctionBlock? {
        isSendingImage ? .imageIsOnItsWay : isSendingFile ? .fileIsOnItsWay : nil
    }

    var controlBlock: FunctionBlock? {
        guard hasPlan else {
            return .needsPlan
        }
        guard !isInputOpen else {
            return nil
        }
        return pictureBlock(for: [.accessibilityMissing, .screenRecordingMissing]) ?? refusal(for: .viewOnly)
    }

    func pictureBlock(for reasons: [InputBlockReason]) -> FunctionBlock? {
        reasons.first { $0 == macBlock }.map(refusal)
    }

    func refusal(for reason: InputBlockReason) -> FunctionBlock {
        .macRefuses(reason, lockedMac: lockedMacStep)
    }

    var deviceKeyboardBlock: FunctionBlock? {
        guard isDeviceKeyboardKnown else {
            return .olderMacApp
        }
        return hasHardwareKeyboard ? .hardwareKeyboardIsOn : nil
    }

    var unlockBlock: FunctionBlock? {
        guard isIPhone else {
            return .onlyOnIPhone
        }
        guard macBlock == .screenLocked else {
            return .macIsUnlocked
        }
        if let controlBlock {
            return controlBlock
        }
        guard isUnlockKnown else {
            return .olderMacApp
        }
        return isUnlockOn ? nil : .unlockIsOff(lockedMacStep)
    }

    func wakeBlock(of mac: PairedHostRecord) -> FunctionBlock? {
        if mac.publicKeyHex == connectedMacKey {
            return .macIsAwake
        }
        return mac.parsedWakeMACAddresses.isEmpty ? .noWakeAddress : nil
    }
}

extension WorkspaceStore {
    var functionFacts: FunctionFacts {
        FunctionFacts(
            isConnected: connectionState.isConnected,
            hasPlan: planAccess == .open || entitlementSnapshot.isUnanswered,
            isInputOpen: isEffectiveInputEnabled,
            macBlock: inputBlockReason,
            lockedMacStep: lockedMacStep,
            isMacUpdateKnown: supportsHostRemoteUpdate,
            isDeviceKeyboardKnown: canKeepTypedLines,
            hasHardwareKeyboard: screenState.hasHardwareKeyboard,
            isFollowKnown: negotiatedProtocolFeatures?.contains(.jobs) == true,
            canWake: canWakeMacs,
            hasAlerts: alerts.isInThisBuild,
            alertBlock: alerts.block,
            hasGroups: !deviceGroups.isEmpty,
            textSizes: macTextSizes,
            canBringWindows: isWindowArrangementKnownToMac,
            isOnlyThisDisplayOffered: offersOnlyThisDisplay,
            isOnlyThisDisplayOn: deviceDisplay.isOnly,
            isBlackScreensOffered: offersBlackScreens,
            areMacScreensBlack: areMacScreensBlack,
            canUseBiometry: faceIDLockController.isLockEnabled || faceIDLockController.canUseBiometrics,
            isIPhone: macUnlockAuthenticator.isSupportedDevice,
            isUnlockKnown: negotiatedProtocolFeatures?.contains(.biometricLockScreenUnlock) == true,
            isUnlockOn: isMacUnlockReady,
            isSendingFile: fileTransferMenuMode != .send,
            isSendingImage: productivity.isClipboardImageOnItsWay,
            hasFullPlan: !entitlementSnapshot.mode.requiresSubscriptionCheck || entitlementSnapshot.plan == .once,
            simulator: simulatorState,
            isPencilKnown: isPencilKnown,
            isGamepadKnown: isGamepadKnown,
            connectedMacKey: activeConnectedHostPublicKeyHex,
            silentMacs: Set(macChoices.filter { !$0.canSwitch && !$0.isPresent }.map(\.id))
        )
    }

    private var macTextSizes: MacTextSizes {
        guard isVirtualDisplayActive else {
            return hasVetroDisplay ? .notShown : .none
        }
        return deviceDisplay.fit?.offersTextSizes == false ? .one : .many
    }

    var controlBlock: FunctionBlock? {
        FunctionNeed.control.block(functionFacts, nil)
    }

    func block(of function: VetroFunction, mac: PairedHostRecord? = nil) -> FunctionBlock? {
        function.block(functionFacts, mac: mac)
    }
}
