import Foundation

public struct DisplayDescriptor: Equatable, Sendable {
    public let id: UInt32
    public let name: String
    public let width: UInt16
    public let height: UInt16
    public let scaleFactor: UInt8

    public init(id: UInt32, name: String, width: UInt16, height: UInt16, scaleFactor: UInt8) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.scaleFactor = scaleFactor
    }
}

public enum ControlMessage: Equatable, Sendable {
    public static let currentProtocolVersion: UInt16 = 11
    public static let maxDisplays = 16
    public static let maxWindows = 64
    public static let maxNameBytes = 128
    public static let maxClipboardBytes = 32 * 1024
    public static let maxSignInURLBytes = 2048

    case hello(HelloPayload)
    case welcome(WelcomePayload)
    case selectDisplay(requestID: UUID, displayID: UInt32)
    case focusWindow(requestID: UUID, identity: WindowIdentity?)
    case setInputEnabled(Bool)
    case requestKeyframe
    case ping(timestampMs: UInt64)
    case pong(timestampMs: UInt64)
    case clipboardFromHost(generation: UInt64, revision: UInt64, text: String)
    case revokeSession(reason: RevokeSessionReason)
    case configureVirtualDisplay(requestID: UUID, request: VirtualDisplayRequest?)
    case displaysUpdated([DisplayDescriptor])
    case listWindows(requestID: UUID)
    case windowList(requestID: UUID, catalogRevision: UInt64, windows: [WindowDescriptor])
    case surfaceChanged(SurfaceOutcome)
    case requestSurfaceSync(requestID: UUID)
    case clientSignInRequest(url: String)
    case clientActivity(ClientActivity)
    case setAudioEnabled(Bool)
    case setMacCursorShown(Bool)
    case audioState(AudioStreamState)
    case fileTransfer(FileTransferStatus)
    case setClipboardSync(enabled: Bool, generation: UInt64)
    case clipboardPush(requestID: UUID, text: String)
    case clipboardPushResult(requestID: UUID, ClipboardPushResult)
    case frontmostApp(FrontmostAppBundleID?)
    case lockMac(requestID: UUID)
    case sleepMac(requestID: UUID)
    case powerActionResult(PowerActionResult)
    case setResourceWatch(enabled: Bool)
    case resourceSnapshot(HostResourceSnapshot)
    case listCareApps(requestID: UUID)
    case careAppList(CareAppList)
    case requestCarePreview(requestID: UUID, target: CarePreviewTarget)
    case carePreview(UninstallPreviewPayload)
    case confirmCarePreview(requestID: UUID, previewID: UUID)
    case cancelCarePreview(requestID: UUID, previewID: UUID)
    case careActionResult(CareActionResult)
    case checkHostUpdate
    case hostUpdateStatus(HostUpdateStatusPayload)
    case installHostUpdate(expectedVersion: String, expectedBuild: String)
    case cancelHostUpdate
    case hostWakeInfo(HostWakeInfo)
    case hostLockState(HostLockStatePayload)
    case requestUnlockChallenge(requestID: UUID)
    case unlockChallenge(UnlockChallengePayload)
    case submitUnlockApproval(UnlockApprovalPayload)
    case unlockResult(UnlockResultPayload)
    case inputBlock(InputBlockReason?)
    case searchMenuCommands(requestID: UUID, text: MenuSearchText)
    case menuSearchAnswer(requestID: UUID, MenuSearchOutcome)
    case runMenuCommand(requestID: UUID, surfaceRevision: UInt64, MenuCommandName)
    case menuRunResult(requestID: UUID, MenuRunOutcome)
    case setOnlyThisDisplay(requestID: UUID, isOn: Bool)
    case onlyThisDisplayState(isOn: Bool)
    case textFocus(TextFocus?)
    case hostAddresses(HostAddressList)
    case cleanup(CleanupMessage)
    case openApps(OpenAppsMessage)
    case hostStatus(HostStatusMessage)
    case windows(WindowsMessage)
    case clipboard(ClipboardMessage)
    case blackScreens(BlackScreensMessage)
    case touch(TouchMessage)
    case approvalRequest(ApprovalRequest)
    case approvalAnswer(ApprovalAnswer)
    case approvalEnded(id: UUID, ApprovalEnd)
    case jobRequest(JobRequest)
    case jobState(JobState)
    case jobAnswerResult(dialogID: UUID, JobAnswerResult)
    case jobSign(dialogID: UUID, number: UInt64)
    case askRequest(id: UUID, AskRequest)
    case askState(id: UUID, AskState)
    case askReadiness(isOn: Bool)
    case macPrompt(MacPrompt?)
    case leaveField(LeaveFieldMessage)
    case passwordFill(PasswordFillMessage)
    case biometricReconfirm(BiometricReconfirmMessage)
    case device(DeviceMessage)

    enum Tag: UInt8 {
        case hello = 1
        case welcome = 2
        case selectDisplay = 3
        case focusWindow = 4
        case setInputEnabled = 5
        case requestKeyframe = 6
        case ping = 7
        case pong = 8
        case clipboardFromHost = 9
        case revokeSession = 10
        case configureVirtualDisplay = 11
        case displaysUpdated = 12
        case listWindows = 13
        case windowList = 14
        case surfaceChanged = 15
        case requestSurfaceSync = 16
        case clientSignInRequest = 17
        case clientActivity = 18
        case setAudioEnabled = 19
        case audioState = 20
        case fileTransfer = 21
        case setClipboardSync = 22
        case clipboardPush = 23
        case clipboardPushResult = 24
        case frontmostApp = 25
        case lockMac = 28
        case sleepMac = 29
        case powerActionResult = 30
        case setResourceWatch = 31
        case resourceSnapshot = 32
        case listCareApps = 33
        case careAppList = 34
        case requestCarePreview = 35
        case carePreview = 36
        case confirmCarePreview = 37
        case cancelCarePreview = 38
        case careActionResult = 39
        case checkHostUpdate = 41
        case hostUpdateStatus = 42
        case installHostUpdate = 43
        case cancelHostUpdate = 44
        case hostWakeInfo = 45
        case hostLockState = 46
        case requestUnlockChallenge = 47
        case unlockChallenge = 48
        case submitUnlockApproval = 49
        case unlockResult = 50
        case inputBlock = 51
        case searchMenuCommands = 52
        case menuSearchAnswer = 53
        case runMenuCommand = 54
        case menuRunResult = 55
        case textFocus = 56
        case setMacCursorShown = 88
        case setOnlyThisDisplay = 89
        case onlyThisDisplayState = 90
        case hostAddresses = 96
        case cleanup = 60
        case openApps = 61
        case hostStatus = 62
        case windows = 63
        case clipboard = 64
        case blackScreens = 65
        case approvalRequest = 100
        case approvalAnswer = 101
        case approvalEnded = 102
        case jobRequest = 103
        case jobState = 104
        case jobAnswerResult = 105
        case askRequest = 106
        case askState = 107
        case macPrompt = 108
        case jobSign = 109
        case leaveField = 110
        case passwordFill = 111
        case passwordTextFocus = 112
        case biometricReconfirm = 113
        case askReadiness = 114
    }

    public func encode() throws(ProtocolError) -> Data {
        var writer = BinaryWriter()
        try encodeInto(&writer)
        return writer.data
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        var reader = BinaryReader(data)
        let rawTag = try reader.readUInt8()
        if let touchTag = TouchMessage.Tag(rawValue: rawTag) {
            let message = try TouchMessage.decode(tag: touchTag, reader: &reader)
            try reader.ensureEmpty()
            return .touch(message)
        }
        if let deviceTag = DeviceMessage.Tag(rawValue: rawTag) {
            let message = try DeviceMessage.decode(tag: deviceTag, reader: &reader)
            try reader.ensureEmpty()
            return .device(message)
        }
        guard let tag = Tag(rawValue: rawTag) else {
            throw .unknownMessageTag(rawTag)
        }
        let message = try decodeBody(tag: tag, reader: &reader)
        try reader.ensureEmpty()
        return message
    }
}
