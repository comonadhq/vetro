import CoreProtocol
import Foundation
import NetworkAdapters

struct OutboundOrdinaryInput {
    let event: InputEvent
    let frame: WireFrame
    let surfaceRevision: UInt64
    let scrollTag: ScrollDispatchTag
    let physicalKeyDown: OutboundPhysicalKeyDown?
}

enum OutboundFrameEntry {
    case control(WireFrame, onResult: (@MainActor (Bool) -> Void)?)
    case careControl(WireFrame, generation: UInt64, onResult: (@MainActor (Bool) -> Void)?)
    case clipboardEnableControl(WireFrame, generation: UInt64)
    case controlWhile(WireFrame, isWanted: @MainActor () -> Bool, onResult: @MainActor (Bool) -> Void)
    case ordinaryInput(OutboundOrdinaryInput)
    case dictatedInput(InputEvent, WireFrame, surfaceRevision: UInt64, dictationEpoch: UInt64)
    case typedInput(InputEvent, WireFrame, surfaceRevision: UInt64)
    case releaseInput(InputEvent, surfaceRevision: UInt64)
}

extension WorkspaceStore {
    func sendControlMessage(_ message: ControlMessage) async {
        _ = await sendControlMessageChecked(message)
    }

    func sendControlMessageChecked(_ message: ControlMessage) async -> Bool {
        guard let transport = activeTransport,
              let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return false
        }
        var didSend = false
        let entry = OutboundFrameEntry.control(frame) { result in
            didSend = result
        }
        await enqueueOrderedFrames([entry], transport: transport, token: activeSessionToken)?.value
        return didSend
    }

    func sendCareControlMessageChecked(_ message: ControlMessage, generation: UInt64) async -> Bool {
        guard let transport = activeTransport,
              canControlHostCare,
              productivity.careGeneration == generation,
              let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return false
        }
        var didSend = false
        let entry = OutboundFrameEntry.careControl(frame, generation: generation) { result in
            didSend = result
        }
        await enqueueOrderedFrames([entry], transport: transport, token: activeSessionToken)?.value
        return didSend
    }

    @discardableResult
    func sendControlMessage(
        _ message: ControlMessage,
        while isWanted: @escaping @MainActor () -> Bool
    ) async -> Bool {
        guard let transport = activeTransport,
              let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return false
        }
        var didSend = false
        let entry = OutboundFrameEntry.controlWhile(frame, isWanted: isWanted) { didSend = $0 }
        await enqueueOrderedFrames([entry], transport: transport, token: activeSessionToken)?.value
        return didSend
    }

    func makeClipboardEnableEntry(generation: UInt64) -> OutboundFrameEntry? {
        guard let payload = try? ControlMessage.setClipboardSync(enabled: true, generation: generation).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return nil
        }
        return .clipboardEnableControl(frame, generation: generation)
    }

    func sendClipboardEnableControl(generation: UInt64) async {
        guard let transport = activeTransport,
              let entry = makeClipboardEnableEntry(generation: generation)
        else {
            return
        }
        await enqueueOrderedFrames([entry], transport: transport, token: activeSessionToken)?.value
    }

    func dispatchDictatedInput(_ event: InputEvent, dictationEpoch: UInt64) async {
        guard let transport = activeTransport,
              connectionState.isConnected,
              isEffectiveInputEnabled,
              isWorkspaceFocused,
              let surfaceRevision = readyInputSurfaceRevision,
              let payload = try? SurfaceInput(surfaceRevision: surfaceRevision, event: event).encode(),
              let frame = try? WireFrame(channel: .input, payload: payload)
        else {
            return
        }
        finishPhoneText()
        let entry = OutboundFrameEntry.dictatedInput(
            event,
            frame,
            surfaceRevision: surfaceRevision,
            dictationEpoch: dictationEpoch
        )
        await enqueueOrderedFrames([entry], transport: transport, token: activeSessionToken)?.value
    }

    func dispatchInputEvents(
        _ events: [InputEvent],
        allowWhileViewOnly: Bool = false,
        allowWhileUnfocused: Bool = false,
        allowKeyUpCleanup: Bool = false
    ) async {
        await enqueueInputEvents(
            events,
            allowWhileViewOnly: allowWhileViewOnly,
            allowWhileUnfocused: allowWhileUnfocused,
            allowKeyUpCleanup: allowKeyUpCleanup
        )?.value
    }

    @discardableResult
    func enqueueInputEvents(
        _ events: [InputEvent],
        allowWhileViewOnly: Bool = false,
        allowWhileUnfocused: Bool = false,
        allowTransientAutoFill: Bool = false,
        allowKeyUpCleanup: Bool = false,
        scrollTag: ScrollDispatchTag = .none,
        preferredSurfaceRevision: UInt64? = nil,
        physicalKeyDown: OutboundPhysicalKeyDown? = nil
    ) -> Task<Void, Never>? {
        guard let transport = activeTransport,
              connectionState.isConnected,
              isEffectiveInputEnabled || allowWhileViewOnly,
              isWorkspaceFocused || allowWhileUnfocused || allowTransientAutoFill
        else {
            return nil
        }
        closeFingerStep(after: events)
        let isCleanupBatch = allowWhileViewOnly || allowWhileUnfocused
        if !isCleanupBatch, events.contains(where: \.isAction) {
            finishPhoneText()
        }
        let surfaceRevision: UInt64
        if isCleanupBatch {
            surfaceRevision = preferredSurfaceRevision ?? cleanupInputSurfaceRevision
        } else if let readyRevision = readyInputSurfaceRevision {
            surfaceRevision = readyRevision
        } else {
            let releases = events.filter(\.isRelease)
            return releases.isEmpty
                ? nil
                : enqueueInputEvents(releases, allowWhileViewOnly: true, allowWhileUnfocused: true)
        }
        let eventsWithModifiers = keyboardForwarder.applyingTappedModifiers(to: events)
        let sendsKeyUps = allowKeyUpCleanup || eventsWithModifiers.count > events.count
        let entries: [OutboundFrameEntry] = eventsWithModifiers.compactMap { event in
            if isCleanupBatch {
                return .releaseInput(event, surfaceRevision: surfaceRevision)
            }
            if event.isRelease {
                return .releaseInput(event, surfaceRevision: surfaceRevision)
            }
            if sendsKeyUps, case .key(_, isDown: false, _) = event {
                return .releaseInput(event, surfaceRevision: surfaceRevision)
            }
            guard let payload = try? SurfaceInput(surfaceRevision: surfaceRevision, event: event).encode(),
                  let frame = try? WireFrame(channel: .input, payload: payload)
            else {
                return nil
            }
            if phoneTyping.isTyping {
                return .typedInput(event, frame, surfaceRevision: surfaceRevision)
            }
            return .ordinaryInput(OutboundOrdinaryInput(
                event: event,
                frame: frame,
                surfaceRevision: surfaceRevision,
                scrollTag: scrollTag,
                physicalKeyDown: physicalKeyDown
            ))
        }
        return enqueueOrderedFrames(entries, transport: transport, token: activeSessionToken)
    }

    @discardableResult
    func enqueueOrderedFrames(
        _ entries: [OutboundFrameEntry],
        transport: any ClientTransportSession,
        token: UUID
    ) -> Task<Void, Never>? {
        guard !entries.isEmpty else {
            return nil
        }
        let previous = sendQueueTail
        sendQueueGeneration &+= 1
        let generation = sendQueueGeneration
        let next = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.activeSessionToken == token else {
                return
            }
            for entry in entries {
                guard !Task.isCancelled, self.activeSessionToken == token else {
                    return
                }
                await self.sendQueuedEntry(entry, over: transport)
            }
            if self.sendQueueGeneration == generation {
                self.sendQueueTail = nil
            }
        }
        sendQueueTail = next
        return next
    }

    private func sendQueuedEntry(
        _ entry: OutboundFrameEntry,
        over transport: any ClientTransportSession
    ) async {
        switch entry {
        case let .control(frame, onResult):
            let didSend = await deliver(frame, over: transport)
            onResult?(didSend)
        case let .careControl(frame, generation, onResult):
            guard canControlHostCare,
                  productivity.careGeneration == generation
            else {
                onResult?(false)
                return
            }
            let didSend = await deliver(frame, over: transport)
            onResult?(didSend)
        case let .clipboardEnableControl(frame, generation):
            guard currentClipboardPolicy.canReceiveHostClipboard,
                  productivity.activeClipboardSyncGeneration == generation
            else {
                return
            }
            try? await transport.sendFrame(frame)
        case let .controlWhile(frame, isWanted, onResult):
            let didSend = isWanted() ? await deliver(frame, over: transport) : false
            onResult(didSend)
        case let .ordinaryInput(ordinary):
            await sendOrdinaryInput(ordinary, over: transport)
        case let .dictatedInput(event, frame, surfaceRevision, dictationEpoch):
            guard productivity.dictationEpoch == dictationEpoch,
                  shouldSendOrdinaryInput(event, revision: surfaceRevision, scrollTag: .none)
            else {
                return
            }
            recordDispatchedInput(event, scrollSource: nil)
            lastDispatchedSurfaceRevision = surfaceRevision
            await deliver(event, in: frame, over: transport)
        case let .typedInput(event, frame, surfaceRevision):
            await sendTypedInput(event, in: frame, surfaceRevision: surfaceRevision, over: transport)
        case let .releaseInput(event, surfaceRevision):
            guard shouldForwardRelease(event),
                  let frame = resolvedReleaseFrame(for: event, surfaceRevision: surfaceRevision)
            else {
                return
            }
            videoRenderer.walkTrace.recordInputSent()
            await deliver(event, in: frame, over: transport)
        }
    }

    private func deliver(_ frame: WireFrame, over transport: any ClientTransportSession) async -> Bool {
        do {
            try await transport.sendFrame(frame)
            return true
        } catch {
            return false
        }
    }

    private func deliver(
        _ event: InputEvent,
        in frame: WireFrame,
        over transport: any ClientTransportSession
    ) async {
        await signHold(over: transport)
        if await deliver(frame, over: transport) {
            notePractice(event)
        }
    }

    private func sendTypedInput(
        _ event: InputEvent,
        in frame: WireFrame,
        surfaceRevision: UInt64,
        over transport: any ClientTransportSession
    ) async {
        guard isInputPermitted, displayFocusState.pendingRequestID == nil,
              displayFocusState.activeOutcome?.surfaceRevision == surfaceRevision
        else {
            return
        }
        recordDispatchedInput(event, scrollSource: nil)
        lastDispatchedSurfaceRevision = surfaceRevision
        await deliver(event, in: frame, over: transport)
    }

    private func sendOrdinaryInput(
        _ ordinary: OutboundOrdinaryInput,
        over transport: any ClientTransportSession
    ) async {
        if case let .repeatPress(token) = ordinary.physicalKeyDown,
           case let .key(scancode, isDown: true, _) = ordinary.event {
            guard dispatchedHeldScancodes.contains(scancode),
                  keyboardForwarder.hasActivePhysicalKeyDown(scancode, token: token)
            else {
                return
            }
        }
        guard shouldSendOrdinaryInput(
            ordinary.event,
            revision: ordinary.surfaceRevision,
            scrollTag: ordinary.scrollTag
        ) else {
            if case let .initial(token) = ordinary.physicalKeyDown,
               case let .key(scancode, isDown: true, _) = ordinary.event,
               !dispatchedHeldScancodes.contains(scancode) {
                keyboardForwarder.clearUnsentPhysicalKeyDown(scancode, token: token)
            }
            return
        }
        recordDispatchedInput(ordinary.event, scrollSource: ordinary.scrollTag.activeSource)
        lastDispatchedSurfaceRevision = ordinary.surfaceRevision
        await deliver(ordinary.event, in: ordinary.frame, over: transport)
    }
}
