import Foundation

extension ControlMessage {
    func encodeInto(_ writer: inout BinaryWriter) throws(ProtocolError) {
        if case let .device(message) = self {
            try message.encode(into: &writer)
            return
        }
        if try encodeCoreMessage(&writer) {
            return
        }
        if try encodeProductivityMessage(&writer) {
            return
        }
        if try encodeClipboardAndShortcutMessage(&writer) {
            return
        }
        if try encodePowerAndResourcesMessage(&writer) {
            return
        }
        if try encodeCareMessage(&writer) {
            return
        }
        if try encodeHostUpdateMessage(&writer) {
            return
        }
        if encodeWakeMessage(&writer) {
            return
        }
        if encodeUnlockMessage(&writer) {
            return
        }
        if try encodeMenuMessage(&writer) || encodeOnlyThisDisplayMessage(&writer) || encodeTextFocus(&writer) {
            return
        }
        if try encodeHostAddressMessage(&writer) || encodeTouchMessage(&writer) {
            return
        }
        try encodeSurfaceMessage(&writer)
    }

    private func encodeCoreMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        switch self {
        case let .hello(hello):
            try Self.encodeHello(hello, into: &writer)
        case let .welcome(welcome):
            try Self.encodeWelcome(welcome, into: &writer)
        case let .setInputEnabled(enabled):
            writer.writeUInt8(Tag.setInputEnabled.rawValue)
            writer.writeBool(enabled)
        case let .inputBlock(reason):
            writer.writeUInt8(Tag.inputBlock.rawValue)
            writer.writeUInt8(reason?.rawValue ?? Self.noInputBlock)
        case .requestKeyframe:
            writer.writeUInt8(Tag.requestKeyframe.rawValue)
        case let .ping(timestampMs):
            writer.writeUInt8(Tag.ping.rawValue)
            writer.writeUInt64(timestampMs)
        case let .pong(timestampMs):
            writer.writeUInt8(Tag.pong.rawValue)
            writer.writeUInt64(timestampMs)
        case let .revokeSession(reason):
            writer.writeUInt8(Tag.revokeSession.rawValue)
            writer.writeUInt8(reason.rawValue)
        case let .clientSignInRequest(url):
            writer.writeUInt8(Tag.clientSignInRequest.rawValue)
            try writer.writeString(url, maxBytes: Self.maxSignInURLBytes)
        case .selectDisplay, .focusWindow, .configureVirtualDisplay,
             .displaysUpdated, .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .touch, .device:
            return false
        }
        return true
    }

    private func encodeSurfaceMessage(_ writer: inout BinaryWriter) throws(ProtocolError) {
        switch self {
        case let .selectDisplay(requestID, displayID):
            writer.writeUInt8(Tag.selectDisplay.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt32(displayID)
        case let .focusWindow(requestID, identity):
            writer.writeUInt8(Tag.focusWindow.rawValue)
            writer.writeUUID(requestID)
            writer.writeBool(identity != nil)
            if let identity {
                Self.encodeWindowIdentity(identity, into: &writer)
            }
        case let .configureVirtualDisplay(requestID, request):
            writer.writeUInt8(Tag.configureVirtualDisplay.rawValue)
            writer.writeUUID(requestID)
            writer.writeBool(request != nil)
            if let request {
                writer.writeUInt32(request.viewport.width)
                writer.writeUInt32(request.viewport.height)
                writer.writeUInt8(request.aspect.rawValue)
            }
        case let .displaysUpdated(displays):
            writer.writeUInt8(Tag.displaysUpdated.rawValue)
            try Self.encodeDisplays(displays, into: &writer)
        case let .listWindows(requestID):
            writer.writeUInt8(Tag.listWindows.rawValue)
            writer.writeUUID(requestID)
        case let .windowList(requestID, catalogRevision, windows):
            try Self.encodeWindowList(requestID, catalogRevision, windows, into: &writer)
        case let .surfaceChanged(outcome):
            writer.writeUInt8(Tag.surfaceChanged.rawValue)
            try Self.encodeSurfaceOutcome(outcome, into: &writer)
        case let .requestSurfaceSync(requestID):
            writer.writeUInt8(Tag.requestSurfaceSync.rawValue)
            writer.writeUUID(requestID)
        case .hello, .welcome, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .touch, .device:
            break
        }
    }

    static func decodeBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self {
        if let core = try decodeCoreBody(tag: tag, reader: &reader) {
            return core
        }
        if let productivity = try decodeProductivityBody(tag: tag, reader: &reader) {
            return productivity
        }
        if let clipboardOrShortcut = try decodeClipboardAndShortcutBody(tag: tag, reader: &reader) {
            return clipboardOrShortcut
        }
        if let powerOrResource = try decodePowerAndResourcesBody(tag: tag, reader: &reader) {
            return powerOrResource
        }
        if let care = try decodeCareBody(tag: tag, reader: &reader) {
            return care
        }
        if let hostUpdate = try decodeHostUpdateBody(tag: tag, reader: &reader) {
            return hostUpdate
        }
        if let wake = try decodeWakeBody(tag: tag, reader: &reader) {
            return wake
        }
        if let unlock = try decodeUnlockBody(tag: tag, reader: &reader) {
            return unlock
        }
        if let menu = try decodeMenuBody(tag: tag, reader: &reader) {
            return menu
        }
        if let onlyThisDisplay = try decodeOnlyThisDisplayBody(tag: tag, reader: &reader) {
            return onlyThisDisplay
        }
        if let focus = try decodeTextFocus(tag: tag, reader: &reader) {
            return focus
        }
        if let hostAddresses = try decodeHostAddressBody(tag: tag, reader: &reader) {
            return hostAddresses
        }
        return try decodeSurfaceBody(tag: tag, reader: &reader)
    }

    private static let noInputBlock: UInt8 = 0

    private static func decodeInputBlockReason(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> InputBlockReason? {
        let raw = try reader.readUInt8()
        guard raw != noInputBlock else {
            return nil
        }
        guard let reason = InputBlockReason(rawValue: raw) else {
            throw .valueOutOfRange("unknown input block reason \(raw)")
        }
        return reason
    }

    private static func decodeCoreBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .hello:
            return try decodeHello(&reader)
        case .welcome:
            return try decodeWelcome(&reader)
        case .setInputEnabled:
            return try .setInputEnabled(reader.readBool())
        case .inputBlock:
            return try .inputBlock(decodeInputBlockReason(&reader))
        case .requestKeyframe:
            return .requestKeyframe
        case .ping:
            return try .ping(timestampMs: reader.readUInt64())
        case .pong:
            return try .pong(timestampMs: reader.readUInt64())
        case .revokeSession:
            let raw = try reader.readUInt8()
            guard let reason = RevokeSessionReason(rawValue: raw) else {
                throw .valueOutOfRange("unknown revoke session reason \(raw)")
            }
            return .revokeSession(reason: reason)
        case .clientSignInRequest:
            return try .clientSignInRequest(url: reader.readString(maxBytes: maxSignInURLBytes))
        case .selectDisplay, .focusWindow, .configureVirtualDisplay,
             .displaysUpdated, .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses:
            return nil
        }
    }

    private static func decodeSurfaceBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self {
        switch tag {
        case .selectDisplay:
            return try .selectDisplay(requestID: reader.readUUID(), displayID: reader.readUInt32())
        case .focusWindow:
            let requestID = try reader.readUUID()
            let identity = try reader.readBool() ? decodeWindowIdentity(&reader) : nil
            return .focusWindow(requestID: requestID, identity: identity)
        case .configureVirtualDisplay:
            return try decodeConfigureVirtualDisplay(&reader)
        case .displaysUpdated:
            return try .displaysUpdated(decodeDisplays(&reader))
        case .listWindows:
            return try .listWindows(requestID: reader.readUUID())
        case .windowList:
            return try decodeWindowList(&reader)
        case .surfaceChanged:
            return try .surfaceChanged(decodeSurfaceOutcome(&reader))
        case .requestSurfaceSync:
            return try .requestSurfaceSync(requestID: reader.readUUID())
        case .hello, .welcome, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .clipboardFromHost, .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses:
            throw .unknownMessageTag(tag.rawValue)
        }
    }

    static func encodeDisplays(
        _ displays: [DisplayDescriptor],
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        guard displays.count <= maxDisplays else {
            throw .valueOutOfRange("display count exceeds \(maxDisplays)")
        }
        writer.writeUInt8(UInt8(displays.count))
        for display in displays {
            writer.writeUInt32(display.id)
            try writer.writeString(display.name, maxBytes: maxNameBytes)
            writer.writeUInt16(display.width)
            writer.writeUInt16(display.height)
            writer.writeUInt8(display.scaleFactor)
        }
    }

    static func decodeDisplays(_ reader: inout BinaryReader) throws(ProtocolError) -> [DisplayDescriptor] {
        let count = try Int(reader.readUInt8())
        guard count <= Self.maxDisplays else {
            throw .valueOutOfRange("display count exceeds \(Self.maxDisplays)")
        }
        var displays: [DisplayDescriptor] = []
        displays.reserveCapacity(count)
        for _ in 0 ..< count {
            let id = try reader.readUInt32()
            let name = try reader.readString(maxBytes: Self.maxNameBytes)
            let width = try reader.readUInt16()
            let height = try reader.readUInt16()
            let scale = try reader.readUInt8()
            displays.append(DisplayDescriptor(id: id, name: name, width: width, height: height, scaleFactor: scale))
        }
        return displays
    }

    private static func decodeConfigureVirtualDisplay(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let requestID = try reader.readUUID()
        guard try reader.readBool() else {
            return .configureVirtualDisplay(requestID: requestID, request: nil)
        }
        let viewport = try ViewportPixels(width: reader.readUInt32(), height: reader.readUInt32())
        let rawAspect = try reader.readUInt8()
        guard let aspect = DisplayAspect(rawValue: rawAspect) else {
            throw .valueOutOfRange("unknown display aspect \(rawAspect)")
        }
        return .configureVirtualDisplay(
            requestID: requestID,
            request: VirtualDisplayRequest(viewport: viewport, aspect: aspect)
        )
    }

    private static func encodeWindowIdentity(_ identity: WindowIdentity, into writer: inout BinaryWriter) {
        writer.writeUInt32(identity.windowID)
        writer.writeInt32(identity.ownerPID)
        writer.writeUInt64(identity.catalogRevision)
    }

    private static func decodeWindowIdentity(_ reader: inout BinaryReader) throws(ProtocolError) -> WindowIdentity {
        let windowID = try reader.readUInt32()
        let ownerPID = try reader.readInt32()
        let catalogRevision = try reader.readUInt64()
        return try WindowIdentity(windowID: windowID, ownerPID: ownerPID, catalogRevision: catalogRevision)
    }

    private static func encodeWindowList(
        _ requestID: UUID,
        _ catalogRevision: UInt64,
        _ windows: [WindowDescriptor],
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        guard catalogRevision > 0 else {
            throw .valueOutOfRange("catalog revision must be positive")
        }
        guard windows.count <= maxWindows else {
            throw .valueOutOfRange("window count exceeds \(maxWindows)")
        }
        writer.writeUInt8(Tag.windowList.rawValue)
        writer.writeUUID(requestID)
        writer.writeUInt64(catalogRevision)
        writer.writeUInt8(UInt8(windows.count))
        for window in windows {
            encodeWindowIdentity(window.identity, into: &writer)
            try writer.writeString(window.title, maxBytes: WindowDescriptor.maxTitleBytes)
            try writer.writeString(window.applicationName, maxBytes: WindowDescriptor.maxApplicationNameBytes)
            writer.writeBool(window.bundleID != nil)
            if let bundleID = window.bundleID {
                try writer.writeString(bundleID, maxBytes: WindowDescriptor.maxBundleIDBytes)
            }
            writer.writeUInt8(window.availability.rawValue)
        }
    }

    private static func decodeWindowList(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let requestID = try reader.readUUID()
        let catalogRevision = try reader.readUInt64()
        guard catalogRevision > 0 else {
            throw .valueOutOfRange("catalog revision must be positive")
        }
        let count = try Int(reader.readUInt8())
        guard count <= Self.maxWindows else {
            throw .valueOutOfRange("window count exceeds \(Self.maxWindows)")
        }
        var windows: [WindowDescriptor] = []
        windows.reserveCapacity(count)
        for _ in 0 ..< count {
            let identity = try decodeWindowIdentity(&reader)
            let title = try reader.readString(maxBytes: WindowDescriptor.maxTitleBytes)
            let appName = try reader.readString(maxBytes: WindowDescriptor.maxApplicationNameBytes)
            let bundleID = try reader.readBool()
                ? reader.readString(maxBytes: WindowDescriptor.maxBundleIDBytes)
                : nil
            let rawAvailability = try reader.readUInt8()
            guard let availability = WindowAvailability(rawValue: rawAvailability) else {
                throw .valueOutOfRange("unknown window availability \(rawAvailability)")
            }
            try windows.append(WindowDescriptor(
                identity: identity,
                title: title,
                applicationName: appName,
                bundleID: bundleID,
                availability: availability
            ))
        }
        return .windowList(requestID: requestID, catalogRevision: catalogRevision, windows: windows)
    }

    private static func encodeSurfaceOutcome(
        _ outcome: SurfaceOutcome,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        writer.writeBool(outcome.requestID != nil)
        if let requestID = outcome.requestID {
            writer.writeUUID(requestID)
        }
        writer.writeUInt64(outcome.surfaceRevision)
        writer.writeBool(outcome.rejection != nil)
        if let rejection = outcome.rejection {
            writer.writeUInt8(rejection.rawValue)
        }
        switch outcome.surface {
        case let .display(info):
            writer.writeUInt8(1)
            writer.writeUInt32(info.displayID)
            writer.writeBool(info.isVirtual)
            writer.writeBool(info.aspect != nil)
            if let aspect = info.aspect {
                writer.writeUInt8(aspect.rawValue)
            }
            writer.writeUInt16(info.width)
            writer.writeUInt16(info.height)
            writer.writeUInt8(info.scaleFactor)
        case let .window(info):
            writer.writeUInt8(2)
            encodeWindowIdentity(info.identity, into: &writer)
            try writer.writeString(info.title, maxBytes: WindowDescriptor.maxTitleBytes)
            try writer.writeString(info.applicationName, maxBytes: WindowDescriptor.maxApplicationNameBytes)
            writer.writeUInt16(info.width)
            writer.writeUInt16(info.height)
            writer.writeUInt8(info.scaleFactor)
        case let .unavailable(reason):
            writer.writeUInt8(3)
            writer.writeUInt8(reason.rawValue)
        }
    }

    private static func decodeSurfaceOutcome(_ reader: inout BinaryReader) throws(ProtocolError) -> SurfaceOutcome {
        let requestID = try reader.readBool() ? reader.readUUID() : nil
        let surfaceRevision = try reader.readUInt64()
        let rejection: SurfaceRejectionReason?
        if try reader.readBool() {
            let rawRejection = try reader.readUInt8()
            guard let parsed = SurfaceRejectionReason(rawValue: rawRejection) else {
                throw .valueOutOfRange("unknown surface rejection \(rawRejection)")
            }
            rejection = parsed
        } else {
            rejection = nil
        }
        let surface = try decodeSurfaceDescriptor(&reader)
        return try SurfaceOutcome(
            requestID: requestID,
            surfaceRevision: surfaceRevision,
            surface: surface,
            rejection: rejection
        )
    }

    private static func decodeSurfaceDescriptor(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> SurfaceDescriptor {
        let kind = try reader.readUInt8()
        switch kind {
        case 1:
            let displayID = try reader.readUInt32()
            let isVirtual = try reader.readBool()
            let aspect: DisplayAspect?
            if try reader.readBool() {
                let rawAspect = try reader.readUInt8()
                guard let parsed = DisplayAspect(rawValue: rawAspect) else {
                    throw .valueOutOfRange("unknown display aspect \(rawAspect)")
                }
                aspect = parsed
            } else {
                aspect = nil
            }
            return try .display(DisplaySurfaceInfo(
                displayID: displayID,
                isVirtual: isVirtual,
                aspect: aspect,
                width: reader.readUInt16(),
                height: reader.readUInt16(),
                scaleFactor: reader.readUInt8()
            ))
        case 2:
            let identity = try decodeWindowIdentity(&reader)
            let title = try reader.readString(maxBytes: WindowDescriptor.maxTitleBytes)
            let appName = try reader.readString(maxBytes: WindowDescriptor.maxApplicationNameBytes)
            return try .window(WindowSurfaceInfo(
                identity: identity,
                title: title,
                applicationName: appName,
                width: reader.readUInt16(),
                height: reader.readUInt16(),
                scaleFactor: reader.readUInt8()
            ))
        case 3:
            let rawReason = try reader.readUInt8()
            guard let reason = SurfaceUnavailableReason(rawValue: rawReason) else {
                throw .valueOutOfRange("unknown surface unavailable reason \(rawReason)")
            }
            return .unavailable(reason)
        default:
            throw .valueOutOfRange("unknown surface descriptor kind \(kind)")
        }
    }
}
