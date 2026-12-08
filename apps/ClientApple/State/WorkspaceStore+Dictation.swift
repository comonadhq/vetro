import CoreProtocol
import Foundation

extension WorkspaceStore {
    var dictationState: ClientDictationState {
        productivity.dictationState
    }

    var currentDictationPolicy: ClientDictationPolicy {
        ClientDictationPolicy(
            isConnected: connectionState.isConnected,
            isEffectiveInputEnabled: isEffectiveInputEnabled,
            isSceneActive: isSceneActive,
            isPrivacyLocked: faceIDLockController.shouldBlockVideoFrames,
            isWorkspaceFocused: isWorkspaceFocused
        )
    }

    func toggleDictation() async {
        if productivity.dictationState.isActive {
            await stopDictation()
        } else {
            await startDictation()
        }
    }

    func startDictation() async {
        guard !productivity.dictationState.isActive else {
            return
        }
        if let blockingReason = currentDictationPolicy.blockingReason {
            productivity.dictationState = Self.blockedDictationState(for: blockingReason)
            return
        }

        productivity.dictationEpoch &+= 1
        let expectedEpoch = productivity.dictationEpoch
        let sessionToken = activeSessionToken
        productivity.dictationState = .preparing

        let startTask = Task<Void, Never> { @MainActor [weak self] in
            await self?.runDictationStart(expectedEpoch: expectedEpoch, sessionToken: sessionToken)
        }
        productivity.dictationStartTask = startTask
        await startTask.value
    }

    private func isDictationStartAuthorized(expectedEpoch: UInt64, sessionToken: UUID) -> Bool {
        !Task.isCancelled
            && productivity.dictationEpoch == expectedEpoch
            && activeSessionToken == sessionToken
            && currentDictationPolicy.canDictate
    }

    private func runDictationStart(expectedEpoch: UInt64, sessionToken: UUID) async {
        defer {
            if productivity.dictationEpoch == expectedEpoch {
                productivity.dictationStartTask = nil
            }
        }
        let permission = await dictationBackend.requestMicrophonePermission()
        guard isDictationStartAuthorized(expectedEpoch: expectedEpoch, sessionToken: sessionToken) else {
            if productivity.dictationEpoch == expectedEpoch {
                productivity.dictationState = .idle
            }
            return
        }
        guard permission == .granted else {
            productivity.dictationState = .failed(DictationBackendError.permissionDenied.userMessage)
            return
        }

        let session: any DictationTranscribingSession
        do {
            session = try await dictationBackend
                .startSession(locale: productivityConfig.dictationLocale) { [weak self] in
                    await MainActor.run {
                        self?
                            .isDictationStartAuthorized(expectedEpoch: expectedEpoch, sessionToken: sessionToken) ??
                            false
                    }
                }
        } catch .cancelled {
            if productivity.dictationEpoch == expectedEpoch {
                productivity.dictationState = .idle
            }
            return
        } catch {
            if productivity.dictationEpoch == expectedEpoch {
                productivity.dictationState = .failed(error.userMessage)
            }
            return
        }

        guard isDictationStartAuthorized(expectedEpoch: expectedEpoch, sessionToken: sessionToken) else {
            await session.cancelImmediately()
            if productivity.dictationEpoch == expectedEpoch {
                productivity.dictationState = .idle
            }
            return
        }

        productivity.activeDictationSession = session
        productivity.dictationState = .listening(volatileText: "")
        productivity.dictationTask = Task { @MainActor [weak self] in
            await self?.consumeDictationEvents(
                from: session,
                expectedEpoch: expectedEpoch,
                sessionToken: sessionToken
            )
        }
    }

    func stopDictation() async {
        guard let session = productivity.activeDictationSession else {
            if productivity.dictationState.isActive {
                cancelDictationSynchronously(reason: .userStopped)
            }
            return
        }
        productivity.dictationState = .finalizing
        let consumerTask = productivity.dictationTask
        await session.finishGracefully()
        await consumerTask?.value
        if productivity.activeDictationSession == nil, productivity.dictationState == .finalizing {
            productivity.dictationState = .idle
        }
    }

    func cancelDictationSynchronously(reason: DictationCancellationReason) {
        let wasActive = productivity.dictationState.isActive
            || productivity.activeDictationSession != nil
            || productivity.dictationStartTask != nil
            || productivity.dictationTask != nil
        guard wasActive else {
            if reason == .privacyLocked || reason == .disconnected {
                productivity.dictationState = .idle
            }
            return
        }
        productivity.dictationEpoch &+= 1
        let detachedSession = productivity.activeDictationSession
        let detachedStartTask = productivity.dictationStartTask
        let detachedTask = productivity.dictationTask
        productivity.activeDictationSession = nil
        productivity.dictationStartTask = nil
        productivity.dictationTask = nil
        detachedStartTask?.cancel()
        detachedTask?.cancel()
        productivity.dictationState = Self.cancelledDictationState(for: reason)
        if let detachedSession {
            Task {
                await detachedSession.cancelImmediately()
            }
        }
    }

    func cancelDictationForFocusLoss(_ pauseReason: KeyboardPauseReason) {
        let reason: DictationCancellationReason = switch pauseReason {
        case .sceneInactive:
            faceIDLockController.shouldBlockVideoFrames ? .privacyLocked : .backgrounded
        case .sessionDisconnected:
            .disconnected
        case .workspaceBlurred, .modalPresented:
            .unfocused
        }
        cancelDictationSynchronously(reason: reason)
    }

    func dismissDictationBanner() {
        if !productivity.dictationState.isActive {
            productivity.dictationState = .idle
        }
    }

    private func consumeDictationEvents(
        from session: any DictationTranscribingSession,
        expectedEpoch: UInt64,
        sessionToken: UUID
    ) async {
        for await event in session.events {
            guard !Task.isCancelled,
                  productivity.dictationEpoch == expectedEpoch,
                  activeSessionToken == sessionToken
            else {
                return
            }
            if let blockingReason = currentDictationPolicy.blockingReason {
                cancelDictationSynchronously(reason: blockingReason)
                return
            }
            switch event {
            case let .volatile(text):
                let cleaned = DictationChunker.stripLineBreaks(text)
                if productivity.dictationState != .finalizing {
                    productivity.dictationState = .listening(volatileText: cleaned)
                }
            case let .finalized(text):
                await dispatchFinalizedDictationText(
                    text,
                    expectedEpoch: expectedEpoch,
                    sessionToken: sessionToken
                )
            case let .interrupted(reason):
                cancelDictationSynchronously(reason: reason)
                return
            }
        }
        if productivity.dictationEpoch == expectedEpoch {
            productivity.activeDictationSession = nil
            productivity.dictationTask = nil
            productivity.dictationState = .idle
        }
    }

    private func dispatchFinalizedDictationText(
        _ text: String,
        expectedEpoch: UInt64,
        sessionToken: UUID
    ) async {
        let chunks = DictationChunker.chunks(text, maxBytes: InputEvent.maxDictatedBytes)
        guard !chunks.isEmpty else {
            return
        }
        for chunk in chunks {
            guard productivity.dictationEpoch == expectedEpoch,
                  activeSessionToken == sessionToken,
                  currentDictationPolicy.canDictate,
                  readyInputSurfaceRevision != nil
            else {
                return
            }
            let event = InputEvent.dictatedText(chunk)
            keyboardForwarder.recordEmittedEvents([event])
            await dispatchDictatedInput(event, dictationEpoch: expectedEpoch)
        }
    }

    private static func blockedDictationState(for reason: DictationCancellationReason) -> ClientDictationState {
        switch reason {
        case .viewOnly:
            .failed("Dictation is unavailable in View-Only mode.")
        case .permissionLost:
            .failed(DictationBackendError.permissionDenied.userMessage)
        case .assetUnavailable:
            .failed(DictationBackendError.onDeviceAssetUnavailable.userMessage)
        case .unsupportedLocale:
            .failed(DictationBackendError.unsupportedLocale.userMessage)
        case .userStopped, .backgrounded, .privacyLocked, .unfocused, .disconnected, .audioUnavailable:
            .idle
        }
    }

    private static func cancelledDictationState(for reason: DictationCancellationReason) -> ClientDictationState {
        switch reason {
        case .permissionLost:
            .failed(DictationBackendError.permissionDenied.userMessage)
        case .assetUnavailable:
            .failed(DictationBackendError.onDeviceAssetUnavailable.userMessage)
        case .unsupportedLocale:
            .failed(DictationBackendError.unsupportedLocale.userMessage)
        case .audioUnavailable:
            .failed("On-device dictation stopped after an audio interruption.")
        case .userStopped, .viewOnly, .backgrounded, .privacyLocked, .unfocused, .disconnected:
            .idle
        }
    }
}
