#if os(macOS)
    import Foundation

    public extension CaptureSessionCoordinator {
        func setShowsCursor(
            _ isShown: Bool,
            onUpdateFailure: @escaping @Sendable (CaptureError) async -> Void
        ) {
            showsCursor = isShown
            onCursorUpdateFailure = onUpdateFailure
            updateRunningPictureIfNeeded()
        }

        func hide(_ processID: Int32) async throws(CaptureError) {
            hiddenProcess.set(processID)
            hideError = nil
            while isHideDue {
                updateRunningPictureIfNeeded()
                await withCheckedContinuation { hideWaiters.append($0) }
                if let hideError {
                    throw hideError
                }
                guard hiddenProcess.contains(processID) else {
                    throw .encoderInvalidated
                }
            }
        }

        func hideNothing() {
            hiddenProcess.set(nil)
            updateRunningPictureIfNeeded()
        }
    }

    extension CaptureSessionCoordinator {
        func captureDidStart(streamID: UUID, configuration: VideoEncoderConfiguration) {
            guard activeStreamID == streamID else {
                return
            }
            runningConfiguration = configuration
            updateRunningPictureIfNeeded()
        }

        func wakeHideWaiters() {
            let waiters = hideWaiters
            hideWaiters = []
            waiters.forEach { $0.resume() }
        }

        private var isHideDue: Bool {
            activeStreamID != nil && activeWindowIdentity == nil
                && runningConfiguration?.hiddenProcessID != hiddenProcess.processID
        }

        private func updateRunningPictureIfNeeded() {
            guard let streamID = activeStreamID, runningConfiguration != nil, updatedStreamID != streamID else {
                return
            }
            updatedStreamID = streamID
            Task { await updateRunningPicture(of: streamID) }
        }

        private func updateRunningPicture(of streamID: UUID) async {
            while activeStreamID == streamID, let running = runningConfiguration,
                  let next = nextPicture(after: running) {
                do throws(CaptureError) {
                    try await captureSource.updateCapture(streamID: streamID, configuration: next)
                } catch {
                    guard activeStreamID == streamID else {
                        return
                    }
                    await stopUpdating(after: error, isHideRefused: next.hiddenProcessID != running.hiddenProcessID)
                    return
                }
                guard activeStreamID == streamID else {
                    return
                }
                runningConfiguration = next
            }
            if updatedStreamID == streamID {
                updatedStreamID = nil
            }
            wakeHideWaiters()
        }

        private func stopUpdating(after error: CaptureError, isHideRefused: Bool) async {
            updatedStreamID = nil
            if isHideRefused {
                hideError = error
            }
            wakeHideWaiters()
            if !isHideRefused {
                await onCursorUpdateFailure?(error)
            }
        }

        private func nextPicture(after running: VideoEncoderConfiguration) -> VideoEncoderConfiguration? {
            if isHideDue {
                return running.hiding(hiddenProcess.processID)
            }
            return running.showsCursor == showsCursor ? nil : running.showingCursor(showsCursor)
        }
    }
#endif
