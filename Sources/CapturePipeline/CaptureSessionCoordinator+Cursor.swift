#if os(macOS)
    import Foundation

    public extension CaptureSessionCoordinator {
        func setShowsCursor(
            _ isShown: Bool,
            onUpdateFailure: @escaping @Sendable (CaptureError) async -> Void
        ) {
            showsCursor = isShown
            onCursorUpdateFailure = onUpdateFailure
            updateShownCursorIfNeeded()
        }
    }

    extension CaptureSessionCoordinator {
        func captureDidStart(streamID: UUID, configuration: VideoEncoderConfiguration) {
            guard activeStreamID == streamID else {
                return
            }
            runningConfiguration = configuration
            updateShownCursorIfNeeded()
        }

        private func updateShownCursorIfNeeded() {
            guard let streamID = activeStreamID, cursorUpdateStreamID != streamID else {
                return
            }
            cursorUpdateStreamID = streamID
            Task { await updateShownCursor(of: streamID) }
        }

        private func updateShownCursor(of streamID: UUID) async {
            while activeStreamID == streamID, let running = runningConfiguration, running.showsCursor != showsCursor {
                let next = running.showingCursor(showsCursor)
                do throws(CaptureError) {
                    try await captureSource.updateCapture(streamID: streamID, configuration: next)
                } catch {
                    guard activeStreamID == streamID else {
                        return
                    }
                    cursorUpdateStreamID = nil
                    await onCursorUpdateFailure?(error)
                    return
                }
                guard activeStreamID == streamID else {
                    return
                }
                runningConfiguration = next
            }
            if cursorUpdateStreamID == streamID {
                cursorUpdateStreamID = nil
            }
        }
    }
#endif
