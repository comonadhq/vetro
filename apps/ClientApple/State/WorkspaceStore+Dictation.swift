import CoreProtocol
import Foundation

extension WorkspaceStore {
    var dictationState: ClientDictationState {
        productivity.dictationState
    }

    var isDictationActive: Bool {
        productivity.isDictationActive
    }

    var isDictationInUse: Bool {
        isDictationActive || productivity.dictationRestart != nil
    }

    var currentDictationPolicy: ClientDictationPolicy {
        ClientDictationPolicy(
            isConnected: connectionState.isConnected,
            isEffectiveInputEnabled: isEffectiveInputEnabled,
            isSceneActive: isActiveOrAsking,
            isPrivacyLocked: faceIDLockController.shouldBlockVideoFrames,
            isWorkspaceFocused: isWorkspaceFocused || isAskingForMicrophone,
            block: inputBlockReason,
            isPasswordField: isPasswordFieldOnMac
        )
    }

    func toggleDictation() async {
        if productivity.dictationState.isActive {
            await stopDictation()
        } else {
            productivity.lastDictatedCharacter = nil
            productivity.dictationJoinsNextText = false
            await startDictation()
        }
    }

    func startDictation() async {
        guard !productivity.dictationState.isActive else {
            return
        }
        if let blockingReason = currentDictationPolicy.blockingReason {
            showInputBlockNotice()
            productivity.dictationState = blockedDictationState(for: blockingReason)
            return
        }

        dismissDictationDownload()
        interruptMicrophone()
        productivity.dictationEpoch &+= 1
        let expectedEpoch = productivity.dictationEpoch
        let sessionToken = activeSessionToken
        productivity.dictationState = .preparing
        productivity.dictationEnd = nil
        productivity.hasDictatedWords = productivity.hasDictatedWords && productivity.dictationJoinsNextText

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
        let permission = await askForMicrophone(with: dictationBackend) { $0.isWorkspaceFocused }
        guard isDictationStartAuthorized(expectedEpoch: expectedEpoch, sessionToken: sessionToken) else {
            if productivity.dictationEpoch == expectedEpoch {
                productivity.dictationState = .idle
            }
            return
        }
        guard permission == .granted else {
            productivity.dictationState = permission == .left ? .idle : .failed(.permissionDenied)
            return
        }

        let session: any DictationTranscribingSession
        let locale = dictationLocale
        do {
            session = try await dictationBackend
                .startSession(locale: locale) { [weak self] in
                    self?.isDictationStartAuthorized(expectedEpoch: expectedEpoch, sessionToken: sessionToken) ?? false
                }
        } catch .cancelled {
            if productivity.dictationEpoch == expectedEpoch {
                productivity.dictationState = .idle
            }
            return
        } catch let .needsDownload(name) {
            if productivity.dictationEpoch == expectedEpoch {
                productivity.dictationState = .idle
                askForDictationFiles(name)
            }
            return
        } catch {
            if productivity.dictationEpoch == expectedEpoch {
                noteSupportDetail(error)
                productivity.dictationState = .failed(error)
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
        waitForQuiet(expectedEpoch: expectedEpoch)
        productivity.dictationTask = Task { @MainActor [weak self] in
            await self?.consumeDictationEvents(
                from: session,
                language: locale.identifier(.bcp47),
                expectedEpoch: expectedEpoch,
                sessionToken: sessionToken
            )
        }
    }

    func stopDictation() async {
        cancelDictationRestart()
        await finishDictation()
    }

    func cancelDictationRestart() {
        productivity.dictationRestart?.cancel()
        productivity.dictationRestart = nil
    }

    func finishDictation(because reason: DictationCancellationReason = .userStopped) async {
        guard reason == .userStopped || dictationState.isMicrophoneOpen else {
            return
        }
        guard let session = productivity.activeDictationSession else {
            if productivity.dictationState.isActive {
                cancelOpenDictation(reason: .userStopped)
            }
            return
        }
        if productivity.dictationState != .finalizing {
            productivity.dictationEnd = reason
        }
        productivity.dictationState = .finalizing
        productivity.dictationQuiet?.cancel()
        let consumerTask = productivity.dictationTask
        let limit = limitTheFinish(expectedEpoch: productivity.dictationEpoch)
        await session.finishGracefully()
        await consumerTask?.value
        limit.cancel()
        if productivity.activeDictationSession == nil, productivity.dictationState == .finalizing {
            productivity.dictationState = .idle
        }
    }

    private func waitForQuiet(expectedEpoch: UInt64) {
        let clock = productivityConfig.voiceClock
        productivity.dictationQuiet?.cancel()
        productivity.dictationQuiet = Task { [weak self] in
            guard await (try? clock.sleep(for: VoiceTiming.longestQuiet)) != nil, let self,
                  productivity.dictationEpoch == expectedEpoch, dictationState.isMicrophoneOpen
            else {
                return
            }
            cancelDictationRestart()
            productivity.dictationQuiet = nil
            await finishDictation(because: .quiet)
        }
    }

    private func limitTheFinish(expectedEpoch: UInt64) -> Task<Void, Never> {
        let clock = productivityConfig.voiceClock
        return Task { [weak self] in
            guard await (try? clock.sleep(for: VoiceTiming.longestFinish)) != nil, let self,
                  productivity.dictationEpoch == expectedEpoch, dictationState == .finalizing
            else {
                return
            }
            cancelOpenDictation(reason: .lateWords)
        }
    }

    func cancelDictationSynchronously(reason: DictationCancellationReason) {
        cancelDictationRestart()
        cancelOpenDictation(reason: reason)
    }

    func cancelOpenDictation(reason: DictationCancellationReason) {
        let wasActive = productivity.dictationState.isActive
            || productivity.activeDictationSession != nil
            || productivity.dictationStartTask != nil
            || productivity.dictationTask != nil
        guard wasActive else {
            let tellsThatThePersonLeft = productivity.dictationState == .failed(.ended(.backgrounded))
            if reason == .disconnected || (reason == .privacyLocked && !tellsThatThePersonLeft) {
                productivity.dictationState = .idle
            }
            return
        }
        let end = productivity.dictationEnd.flatMap { $0.keepsLastWords ? $0 : nil } ?? reason
        productivity.dictationEpoch &+= 1
        let detachedSession = productivity.activeDictationSession
        let detachedStartTask = productivity.dictationStartTask
        let detachedTask = productivity.dictationTask
        productivity.activeDictationSession = nil
        productivity.dictationStartTask = nil
        productivity.dictationTask = nil
        productivity.dictationQuiet?.cancel()
        detachedStartTask?.cancel()
        detachedTask?.cancel()
        productivity.dictationState = Self.cancelledDictationState(for: reason == .disconnected ? reason : end)
        if reason == .viewOnly || reason == .blocked {
            showInputBlockNotice()
        }
        if let detachedSession {
            Task {
                await detachedSession.cancelImmediately()
            }
        }
    }

    func passwordFieldMayHaveChanged() {
        if !isPasswordFieldOnMac, dictationState == .failed(.ended(.passwordField)) {
            productivity.dictationState = .idle
        }
        closeMicrophoneIfBlocked()
    }

    func closeMicrophoneIfBlocked() {
        switch currentDictationPolicy.blockingReason {
        case let reason? where reason == .viewOnly || reason == .blocked || reason == .passwordField:
            cancelDictationSynchronously(reason: reason)
        default:
            break
        }
        if !canAsk {
            voiceRemote.closeMicrophone()
        }
    }

    func cancelDictationForFocusLoss(_ pauseReason: KeyboardPauseReason) {
        if isAskingForMicrophone, pauseReason == .sceneInactive || pauseReason == .workspaceBlurred {
            return
        }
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
        if hasDictationFailed {
            productivity.dictationState = .idle
        } else {
            dismissDictationDownload()
        }
    }

    private func consumeDictationEvents(
        from session: any DictationTranscribingSession,
        language: String,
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
            if dictationState.isMicrophoneOpen {
                waitForQuiet(expectedEpoch: expectedEpoch)
            }
            switch event {
            case let .volatile(text):
                let cleaned = DictationChunker.stripLineBreaks(text)
                productivity.hasDictatedWords = productivity.hasDictatedWords || !cleaned.isEmpty
                if productivity.dictationState != .finalizing {
                    productivity.dictationState = .listening(volatileText: cleaned)
                }
            case let .finalized(text):
                await dispatchFinalizedDictationText(
                    joinedAfterSwitch(text, in: language),
                    expectedEpoch: expectedEpoch,
                    sessionToken: sessionToken
                )
            case let .interrupted(reason):
                guard reason.keepsLastWords else {
                    cancelDictationSynchronously(reason: reason)
                    return
                }
                cancelDictationRestart()
                Task { await finishDictation(because: reason) }
            }
        }
        if productivity.dictationEpoch == expectedEpoch {
            productivity.activeDictationSession = nil
            productivity.dictationTask = nil
            productivity.dictationState = Self.cancelledDictationState(for: finishedDictationEnd)
        }
    }

    private var finishedDictationEnd: DictationCancellationReason {
        let end = productivity.dictationEnd ?? .userStopped
        let hasNothingToTell = productivity.hasDictatedWords || productivity.dictationRestart != nil
            || productivity.dictationDownload != nil
        return end != .userStopped || hasNothingToTell ? end : .heardNothing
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
        productivity.hasDictatedWords = true
        productivity.lastDictatedCharacter = chunks.last?.last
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

    private func blockedDictationState(for reason: DictationCancellationReason) -> ClientDictationState {
        switch reason {
        case .viewOnly:
            inputBlockReason == nil ? .failed(.ended(.viewOnly)) : .idle
        case .passwordField:
            .failed(.ended(.passwordField))
        case .permissionLost:
            .failed(.permissionDenied)
        case .assetUnavailable:
            .failed(.onDeviceAssetUnavailable)
        case .unsupportedLocale:
            .failed(.unsupportedLocale)
        case .userStopped, .blocked, .backgrounded, .privacyLocked, .unfocused, .disconnected, .audioUnavailable,
             .microphoneChanged, .microphoneTaken, .quiet, .lateWords, .heardNothing:
            .idle
        }
    }

    private static func cancelledDictationState(for reason: DictationCancellationReason) -> ClientDictationState {
        switch reason {
        case .permissionLost:
            .failed(.permissionDenied)
        case .assetUnavailable:
            .failed(.onDeviceAssetUnavailable)
        case .unsupportedLocale:
            .failed(.unsupportedLocale)
        case .audioUnavailable, .passwordField, .microphoneChanged, .microphoneTaken, .quiet, .lateWords,
             .heardNothing, .backgrounded, .unfocused:
            .failed(.ended(reason))
        case .privacyLocked:
            .failed(.ended(.backgrounded))
        case .userStopped, .viewOnly, .blocked, .disconnected:
            .idle
        }
    }
}
