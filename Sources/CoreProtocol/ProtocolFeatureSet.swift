import Foundation

public struct ProtocolFeatureSet: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public static let virtualDisplay = Self(rawValue: 1 << 0)
    public static let systemAudio = Self(rawValue: 1 << 1)
    public static let fileDrop = Self(rawValue: 1 << 2)
    public static let clipboardSync = Self(rawValue: 1 << 3)
    public static let frontmostAppShortcuts = Self(rawValue: 1 << 4)
    public static let trackpadGestures = Self(rawValue: 1 << 5)
    public static let hardwareMediaKeys = Self(rawValue: 1 << 6)
    public static let powerAndResources = Self(rawValue: 1 << 7)
    public static let hostCare = Self(rawValue: 1 << 8)
    public static let hostRemoteUpdate = Self(rawValue: 1 << 9)
    public static let shortNoisePowerAction = Self(rawValue: 1 << 10)
    public static let wakeOnLAN = Self(rawValue: 1 << 11)
    public static let biometricLockScreenUnlock = Self(rawValue: 1 << 12)
    public static let inputBlockReasons = Self(rawValue: 1 << 13)
    public static let menuCommands = Self(rawValue: 1 << 14)
    public static let textEntry = Self(rawValue: 1 << 15)
    public static let quitReason = Self(rawValue: 1 << 22)
    public static let macCursorChoice = Self(rawValue: 1 << 23)
    public static let newAddresses = Self(rawValue: 1 << 24)
    public static let approvals = Self(rawValue: 1 << 26)
    public static let agentCommands = Self(rawValue: 1 << 27)
    public static let jobs = Self(rawValue: 1 << 28)
    public static let ask = Self(rawValue: 1 << 29)
    public static let macPrompts = Self(rawValue: 1 << 30)
    public static let leaveField = Self(rawValue: 1 << 31)
    public static let onlyThisDisplay = Self(rawValue: 1 << 32)
    public static let groupedCleanup = Self(rawValue: 1 << 16)
    public static let windowArrangement = Self(rawValue: 1 << 17)
    public static let clipboardImages = Self(rawValue: 1 << 18)
    public static let largeFiles = Self(rawValue: 1 << 19)
    public static let blackScreens = Self(rawValue: 1 << 20)
    public static let mouseSideButtons = Self(rawValue: 1 << 33)
    public static let simulatorFingers = Self(rawValue: 1 << 34)
    public static let pencil = Self(rawValue: 1 << 35)
    public static let gamepad = Self(rawValue: 1 << 36)
    public static let microphone = Self(rawValue: 1 << 37)
    public static let touchContent = Self(rawValue: 1 << 38)

    public static let companion = Self(rawValue: 1 << 39)

    public static let windowIcons = Self(rawValue: 1 << 40)

    public static let macHardwareIcon = Self(rawValue: 1 << 41)

    public static let askGuidance = Self(rawValue: 1 << 42)

    public static let directGamepad = Self(rawValue: 1 << 43)
    public static let permissionPrompts = Self(rawValue: 1 << 44)
    public static let passwordPromptFill = Self(rawValue: 1 << 45)
    public static let passwordTextFocus = Self(rawValue: 1 << 46)
    public static let macPromptApprovals = Self(rawValue: 1 << 47)
    public static let biometricReconfirm = Self(rawValue: 1 << 48)
    public static let askReadiness = Self(rawValue: 1 << 49)
    public static let keyLabels = Self(rawValue: 1 << 50)

    public static let v1Baseline: Self = [
        .virtualDisplay,
        .systemAudio,
        .fileDrop,
        .clipboardSync,
        .frontmostAppShortcuts,
        .trackpadGestures,
        .hardwareMediaKeys,
        .powerAndResources,
        .hostCare,
        .hostRemoteUpdate,
        .shortNoisePowerAction,
        .wakeOnLAN,
        .biometricLockScreenUnlock,
        .inputBlockReasons,
        .menuCommands,
        .textEntry,
        .quitReason,
        .macCursorChoice,
        .newAddresses,
        .onlyThisDisplay, .groupedCleanup, .windowArrangement, .clipboardImages, .largeFiles, .blackScreens,
        .mouseSideButtons, .simulatorFingers, .pencil, .gamepad,
        .touchContent, .companion, .windowIcons, .macHardwareIcon, .askGuidance,
        .approvals, .agentCommands, .jobs, .ask, .macPrompts, .leaveField, .permissionPrompts,
        .passwordPromptFill, .passwordTextFocus, .macPromptApprovals, .biometricReconfirm, .askReadiness,
        .keyLabels
    ]

    public static func negotiateFeatures(_ local: Self, _ remote: Self) -> Self {
        local.intersection(remote)
    }
}

public struct HelloPayload: Equatable, Sendable {
    public let protocolVersion: UInt16
    public let deviceName: String
    public let supportsHEVC: Bool
    public let features: ProtocolFeatureSet

    public init(
        protocolVersion: UInt16 = ControlMessage.currentProtocolVersion,
        deviceName: String,
        supportsHEVC: Bool,
        features: ProtocolFeatureSet = .v1Baseline
    ) {
        self.protocolVersion = protocolVersion
        self.deviceName = deviceName
        self.supportsHEVC = supportsHEVC
        self.features = features
    }
}

public struct WelcomePayload: Equatable, Sendable {
    public let protocolVersion: UInt16
    public let hostName: String
    public let displays: [DisplayDescriptor]
    public let inputEnabled: Bool
    public let features: ProtocolFeatureSet

    public init(
        protocolVersion: UInt16 = ControlMessage.currentProtocolVersion,
        hostName: String,
        displays: [DisplayDescriptor],
        inputEnabled: Bool,
        features: ProtocolFeatureSet = .v1Baseline
    ) {
        self.protocolVersion = protocolVersion
        self.hostName = hostName
        self.displays = displays
        self.inputEnabled = inputEnabled
        self.features = features
    }
}
