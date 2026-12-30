import AccessibilityReader
import AskEngine
import CapturePipeline
import CoreProtocol
import Foundation
import Vision

enum AskButtonReader {
    @concurrent
    static func matches(_ words: String, in image: CGImage) async -> Bool {
        guard !Task.isCancelled else { return false }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return false
        }
        guard !Task.isCancelled, let results = request.results, results.count == 1,
              let line = results.first?.topCandidates(1).first, line.confidence >= 0.5 else { return false }
        return line.string.compare(words, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
    }
}

extension HostSessionController {
    func readAskButtonLabels(_ value: Bool) {
        interruptAsk(.stopped)
        ask.services.assistant.setReadsButtons(value)
    }

    func readButton(named words: String, in look: ScreenLook, front: FrontApp, run: AskRun) async -> AskTarget? {
        guard !look.unnamedButtons.isEmpty, AskFinder.canNameButton(words),
              let task = ask.task, task.state.id == run.id, !task.stop.isSet,
              ask.services.assistant.readsButtons, let picture = await inputEngine.shownPicture else { return nil }
        let live = makeLiveMenuSendAuthorization()
        let allowed: @Sendable () -> Bool = { [stop = task.stop] in
            !stop.isSet && live.isAuthorized() && !Task.isCancelled
        }
        var match: (UnnamedButton, PictureFrame)?
        var waitedForFresh = false
        for button in look.unnamedButtons {
            guard allowed(), frontmostAppObserver.frontApp() == front else { return nil }
            let box = button.frame
            guard let area = picture.frame(x: box.minX, y: box.minY, width: box.width, height: box.height),
                  await accessibilityReader.isVisible(button, in: look, while: allowed) else { continue }
            let freshness: FrameFreshnessPolicy = waitedForFresh
                ? .latest
                : .waitForFresh(timeout: .milliseconds(250), requireFresh: false)
            waitedForFresh = true
            guard let image = await captureCoordinator.sharedButton(
                area, ownerID: run.sessionID, revision: picture.revision, freshness: freshness, while: allowed
            ), allowed(), await AskButtonReader.matches(words, in: image) else { continue }
            guard match == nil else { return nil }
            match = (button, area)
        }
        guard let (button, area) = match,
              await accessibilityReader.isVisible(button, in: look, while: allowed),
              await inputEngine.shownPicture?.revision == picture.revision,
              frontmostAppObserver.frontApp() == front, ask.task === task, allowed() else { return nil }
        return try? AskTarget(name: words, kind: .button, frame: area, isInWebPage: false)
    }
}
