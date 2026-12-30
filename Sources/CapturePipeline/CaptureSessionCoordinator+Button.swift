#if os(macOS)
    import CoreImage
    import CoreProtocol
    import Foundation

    public extension CaptureSessionCoordinator {
        func waitForFreshFrame(
            ownerID: UUID,
            revision: UInt64,
            timeout: Duration = .milliseconds(250),
            while allowed: @escaping @Sendable () -> Bool
        ) async -> Bool {
            guard isCapturing, activeOwnerID == ownerID, activeSurfaceRevision == revision,
                  allowed(), !Task.isCancelled else { return false }
            if hasFreshSentFrame { return true }
            let epoch = captureEpoch
            let deadline = ContinuousClock.now + timeout
            while isCapturing, activeOwnerID == ownerID, activeSurfaceRevision == revision,
                  captureEpoch == epoch, allowed(), !Task.isCancelled {
                if hasFreshSentFrame { return true }
                let remaining = ContinuousClock.now.duration(to: deadline)
                guard remaining > .zero else { return false }
                let waiterID = UUID()
                let timer = Task { [weak self] in
                    guard await (try? Task.sleep(for: remaining)) != nil else { return }
                    await self?.wakeFreshFrameWaiter(id: waiterID)
                }
                await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        if Task.isCancelled {
                            continuation.resume()
                        } else {
                            freshFrameWaiters[waiterID] = continuation
                        }
                    }
                } onCancel: {
                    Task { [weak self] in await self?.wakeFreshFrameWaiter(id: waiterID) }
                }
                timer.cancel()
            }
            return isCapturing && activeOwnerID == ownerID && activeSurfaceRevision == revision
                && captureEpoch == epoch && allowed() && !Task.isCancelled && hasFreshSentFrame
        }

        func sharedButton(
            _ area: PictureFrame,
            ownerID: UUID,
            revision: UInt64,
            freshness: FrameFreshnessPolicy = .waitForFresh(timeout: .milliseconds(250), requireFresh: false),
            while allowed: @escaping @Sendable () -> Bool
        ) async -> CGImage? {
            if case let .waitForFresh(timeout, requireFresh) = freshness,
               frameFence.requiredAfterTimestampUs > 0, !hasFreshSentFrame {
                let arrived = await waitForFreshFrame(
                    ownerID: ownerID, revision: revision, timeout: timeout, while: allowed
                )
                if requireFresh, !arrived { return nil }
            }
            guard isCapturing, activeOwnerID == ownerID, activeSurfaceRevision == revision,
                  let frame = latestFrame, frame.isSent, allowed(), !Task.isCancelled else { return nil }
            let epoch = captureEpoch
            let image = await frame.buffer.buttonImage(area)
            guard isCapturing, activeOwnerID == ownerID, activeSurfaceRevision == revision,
                  captureEpoch == epoch, allowed(), !Task.isCancelled else { return nil }
            if case .waitForFresh(_, true) = freshness, !frameFence.isSatisfied(by: frame.timestampUs) {
                return nil
            }
            return image
        }
    }

    extension CaptureSessionCoordinator {
        var hasFreshSentFrame: Bool {
            guard let frame = latestFrame, frame.isSent else { return false }
            return frameFence.isSatisfied(by: frame.timestampUs)
        }

        func wakeFreshFrameWaiters() {
            let waiters = freshFrameWaiters.values
            freshFrameWaiters.removeAll()
            for waiter in waiters {
                waiter.resume()
            }
        }

        func wakeFreshFrameWaiter(id: UUID) {
            freshFrameWaiters.removeValue(forKey: id)?.resume()
        }
    }

    private extension CapturedPixelBuffer {
        static let renderer = CIContext(options: [.cacheIntermediates: false])

        @concurrent
        func buttonImage(_ frame: PictureFrame) async -> CGImage? {
            let scaleX = CGFloat(width) / CGFloat(PictureFrame.whole)
            let scaleY = CGFloat(height) / CGFloat(PictureFrame.whole)
            let left = ceil(CGFloat(frame.x) * scaleX)
            let right = floor(CGFloat(Int(frame.x) + Int(frame.width)) * scaleX)
            let bottom = ceil(CGFloat(PictureFrame.whole - Int(frame.y) - Int(frame.height)) * scaleY)
            let top = floor(CGFloat(PictureFrame.whole - Int(frame.y)) * scaleY)
            let rect = CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
            guard rect.width >= 12, rect.height >= 10, rect.width <= 1320, rect.height <= 300 else { return nil }
            return Self.renderer.createCGImage(CIImage(cvPixelBuffer: rawValue), from: rect)
        }
    }
#endif
