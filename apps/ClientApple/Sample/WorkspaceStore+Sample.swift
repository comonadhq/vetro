import CoreProtocol
import Foundation

struct SampleReceiver {
    let input: @MainActor (InputEvent) -> Void
    let kind: @MainActor (PointQuestion) -> PointKind
    let end: @MainActor () -> Void
}

extension WorkspaceStore {
    var isSample: Bool {
        sampleReceiver != nil
    }

    var canSendInput: Bool {
        activeTransport != nil || isSample
    }

    var shownStore: WorkspaceStore {
        firstScreen.sample?.store ?? self
    }

    func openSample(renderer: HardwareVideoRenderer = HardwareVideoRenderer()) {
        guard !isSample, firstScreen.sample == nil, pairedHosts.isEmpty, operationState == .idle,
              !faceIDLockController.shouldBlockVideoFrames
        else {
            return
        }
        firstScreen.sample = SampleVisit(beside: self, renderer: renderer)
    }

    func endSample() {
        guard let sample = firstScreen.sample else {
            return
        }
        firstScreen.sample = nil
        firstScreen.hasTriedSample = true
        sample.end()
    }

    func playSample(_ event: InputEvent, isRelease: Bool, surfaceRevision: UInt64, tag: ScrollDispatchTag = .none) {
        guard let sampleReceiver else {
            return
        }
        guard isRelease else {
            guard shouldSendOrdinaryInput(event, revision: surfaceRevision, scrollTag: tag) else {
                return
            }
            recordDispatchedInput(event, scrollSource: tag.activeSource)
            lastDispatchedSurfaceRevision = surfaceRevision
            sampleReceiver.input(event)
            notePractice(event)
            return
        }
        guard shouldForwardRelease(event) else {
            return
        }
        let release = resolvedRelease(of: event, surfaceRevision: surfaceRevision)
        sampleReceiver.input(release)
        notePractice(release)
    }

    func closePageForLock() {
        openPage = nil
        isModalPresented = false
    }

    func typeInSample(_ characters: String, modifiers: KeyModifiers) -> Bool {
        guard isSample, modifiers.isDisjoint(with: [.command, .control]), characters.count == 1,
              characters.rangeOfCharacter(from: .controlCharacters) == nil
        else {
            return false
        }
        if !isToolFanOpen {
            enqueueInputEvents([.typedText(characters, deleting: 0)])
        }
        return true
    }

    func answerSampleTouch(_ message: TouchMessage) {
        guard let sampleReceiver, case let .kindQuestion(question) = message else {
            return
        }
        let kind = sampleReceiver.kind(question)
        Task { applyKindAnswer(kind, number: question.number) }
    }
}
