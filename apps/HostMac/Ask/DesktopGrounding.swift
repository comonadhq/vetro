import AccessibilityReader
import AppKit
import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation

struct HostFinderSelectionPort: Sendable {
    let selectedFiles: @Sendable (FrontApp, AccessibilityReader) async -> SelectedFilesResult

    static let live = Self { front, reader in
        guard front.app.bundleID.value == "com.apple.finder" else { return .files([]) }
        switch await reader.selectedFileURLs(in: front) {
        case .tooMany:
            return .tooMany
        case let .files(raw):
            guard raw.count <= 50 else { return .tooMany }
            return .files(raw.filter { url in
                url.isFileURL && !NamedTargetResolver.isProtectedPath(url.path(percentEncoded: false))
            })
        }
    }
}

extension DesktopAsk {
    enum PointedLookup {
        case matched(ScreenControl)
        case refused(AskEnd)
    }

    enum FrozenFinderSelection {
        case files([URL])
        case tooMany
        case unavailable
    }

    private static func isSelectedFilesRequest(_ text: String) -> Bool {
        FilingRequest(FollowUp.withoutOpening(text))?.isSelectedFiles == true
    }

    func freezeGroundingIfNeeded(for spoken: String, on mac: HostSessionController) {
        let detectedCue: DeicticCue? = DeicticCue.detect(in: spoken)
            ?? (Self.isSelectedFilesRequest(spoken) ? .theseItems : nil)
        guard mac.ask.isOn,
              mac.currentInputBlock == nil,
              let cue = detectedCue,
              let front = mac.frontmostAppObserver.frontApp(),
              front.canAsk,
              mac.ask.services.preferences.permits(front.app.bundleID.value)
        else { return }
        if let existing = talk.frozenTarget {
            if existing.hasFinderSelection,
               existing.snapshot.source != .finderSelection,
               isFinderSelectionCue(cue, spoken: spoken, front: front) {
                promoteFrozenFinderSelection(existing, cue: cue)
            }
            return
        }
        let now = ContinuousClock.now
        if isFinderSelectionCue(cue, spoken: spoken, front: front) {
            freezeFinderSelection(cue: cue, front: front, at: now, on: mac)
            return
        }
        guard mac.ask.services.preferences.pointing else { return }
        freezePointerAnchor(cue: cue, front: front, at: now, on: mac)
    }

    private func promoteFrozenFinderSelection(_ existing: DesktopTalk.FrozenTarget, cue: DeicticCue) {
        let summary = Self.selectionSummary(urls: existing.finderSelection, tooMany: existing.finderSelectionTooMany)
        let promoted = GroundingSnapshot(
            cue: cue,
            appName: existing.snapshot.appName,
            bundleID: existing.snapshot.bundleID,
            windowTitle: existing.snapshot.windowTitle,
            point: nil,
            selectionSummary: existing.isResolved ? summary : "Selected files",
            source: .finderSelection,
            capturedAt: existing.snapshot.capturedAt
        )
        talk.frozenTarget = DesktopTalk.FrozenTarget(
            id: existing.id,
            snapshot: promoted,
            focusedWindow: existing.focusedWindow,
            windowReference: existing.windowReference,
            question: existing.question,
            controlElement: existing.controlElement,
            controlKind: existing.controlKind,
            finderSelection: existing.finderSelection,
            finderSelectionTooMany: existing.finderSelectionTooMany,
            hasFinderSelection: true,
            isResolved: existing.isResolved
        )
    }

    private static func sanitizeFinderSelection(_ result: SelectedFilesResult) -> (urls: [URL], tooMany: Bool) {
        switch result {
        case .tooMany:
            return ([], true)
        case let .files(raw):
            guard raw.count <= 50 else { return ([], true) }
            let filtered = raw.filter {
                $0.isFileURL && !NamedTargetResolver.isProtectedPath($0.path(percentEncoded: false))
            }
            return (filtered, false)
        }
    }

    private static func selectionSummary(urls: [URL], tooMany: Bool) -> String? {
        if tooMany { return "More than 50 selected files" }
        if urls.count == 1, let only = urls.first { return "1 selected file (\(only.lastPathComponent))" }
        return urls.isEmpty ? nil : "\(urls.count) selected files"
    }

    private func freezePointerAnchor(
        cue: DeicticCue, front: FrontApp, at now: ContinuousClock.Instant, on mac: HostSessionController
    ) {
        let local = currentHostPointer()
        let touch = validClientTouchAnchor(for: front, on: mac)
        let picked = GroundingAnchorPicker.pick(
            hostPointer: local?.point,
            hostMovedAt: local?.movedAt,
            clientTouch: touch?.point,
            clientTouchedAt: touch?.capturedAt,
            now: now
        )
        let source = picked?.source ?? .focusedWindow
        let point = picked?.point
        if let point { pointingAt = CGPoint(x: point.x, y: point.y) }
        let isFinder = front.app.bundleID.value == "com.apple.finder"
        let initial = GroundingSnapshot(
            cue: cue,
            appName: front.app.name,
            bundleID: front.app.bundleID.value,
            windowTitle: nil,
            point: point,
            source: source,
            capturedAt: now
        )
        let target = DesktopTalk.FrozenTarget(snapshot: initial, hasFinderSelection: isFinder)
        let targetID = target.id
        talk.frozenTarget = target
        let halts = talk.halts
        let port = talk.finderSelection
        talk.groundingTask?.cancel()
        talk.groundingTask = Task { [weak self, weak mac] in
            guard let self, let mac else { return }
            let initialWindow = isFinder ? await mac.accessibilityReader.focusedWindow(in: front) : nil
            let selection = isFinder ? await port.selectedFiles(front, mac.accessibilityReader) : nil
            let answer = await mac.accessibilityReader.readScreenCached(front, includeWindowTitle: true)
            guard !Task.isCancelled, self.talk.halts == halts,
                  let current = self.talk.frozenTarget,
                  current.id == targetID,
                  mac.frontmostAppObserver.frontApp() == front,
                  case let .read(look) = answer, look.reading.isComplete,
                  !isFinder || look.focusedWindow == initialWindow else { return }
            self.talk.frozenTarget = Self.resolvedPointerTarget(
                current: current,
                front: front,
                look: look,
                anchor: (point, source),
                selection: selection
            )
        }
    }

    private static func resolvedPointerTarget(
        current: DesktopTalk.FrozenTarget,
        front: FrontApp,
        look: ScreenLook,
        anchor: (point: GroundingPoint?, source: GroundingSnapshot.Source),
        selection: SelectedFilesResult?
    ) -> DesktopTalk.FrozenTarget {
        let isFinder = front.app.bundleID.value == "com.apple.finder"
        let (urls, tooMany) = selection.map(sanitizeFinderSelection) ?? ([], false)
        let asSelection = current.snapshot.source == .finderSelection
        let hit: ScreenControl? = anchor.point.flatMap { point in
            let cgPoint = CGPoint(x: point.x, y: point.y)
            let matches = look.locatedControls.filter { look.frame(of: $0)?.contains(cgPoint) == true }
            return matches.count == 1 ? matches[0] : nil
        }
        let updated = GroundingSnapshot(
            cue: current.snapshot.cue,
            appName: front.app.name,
            bundleID: front.app.bundleID.value,
            windowTitle: look.windowTitle,
            point: asSelection ? nil : anchor.point,
            controlName: asSelection ? nil : hit?.name,
            selectionSummary: asSelection ? selectionSummary(urls: urls, tooMany: tooMany) : nil,
            source: asSelection ? .finderSelection : anchor.source,
            capturedAt: current.snapshot.capturedAt
        )
        return DesktopTalk.FrozenTarget(
            id: current.id,
            snapshot: updated,
            focusedWindow: look.focusedWindow,
            windowReference: look.window,
            question: look.question,
            controlElement: hit.flatMap { look.element(for: $0) },
            controlKind: hit?.kind,
            finderSelection: urls,
            finderSelectionTooMany: tooMany,
            hasFinderSelection: isFinder,
            isResolved: true
        )
    }

    private func isFinderSelectionCue(_ cue: DeicticCue, spoken: String, front: FrontApp) -> Bool {
        guard front.app.bundleID.value == "com.apple.finder" else { return false }
        if cue == .theseItems { return true }
        return cue == .thisItem && spoken.lowercased().contains(/\b(?:files?|items?|selection)\b/)
    }

    private func freezeFinderSelection(
        cue: DeicticCue, front: FrontApp, at now: ContinuousClock.Instant, on mac: HostSessionController
    ) {
        let initial = GroundingSnapshot(
            cue: cue,
            appName: front.app.name,
            bundleID: front.app.bundleID.value,
            windowTitle: nil,
            point: nil,
            selectionSummary: "Selected files",
            source: .finderSelection,
            capturedAt: now
        )
        let target = DesktopTalk.FrozenTarget(snapshot: initial, hasFinderSelection: true)
        let targetID = target.id
        talk.frozenTarget = target
        let halts = talk.halts
        let port = talk.finderSelection
        talk.groundingTask?.cancel()
        talk.groundingTask = Task { [weak self, weak mac] in
            guard let self, let mac else { return }
            let initialWindow = await mac.accessibilityReader.focusedWindow(in: front)
            let result = await port.selectedFiles(front, mac.accessibilityReader)
            guard !Task.isCancelled,
                  self.talk.halts == halts,
                  self.talk.frozenTarget?.id == targetID,
                  mac.frontmostAppObserver.frontApp() == front else { return }
            let screen = await mac.accessibilityReader.readScreenCached(front, includeWindowTitle: true)
            guard !Task.isCancelled,
                  self.talk.halts == halts,
                  self.talk.frozenTarget?.id == targetID,
                  mac.frontmostAppObserver.frontApp() == front,
                  case let .read(look) = screen,
                  look.focusedWindow == initialWindow
            else { return }
            let (urls, tooMany) = Self.sanitizeFinderSelection(result)
            let updated = GroundingSnapshot(
                cue: cue,
                appName: front.app.name,
                bundleID: front.app.bundleID.value,
                windowTitle: look.windowTitle,
                point: nil,
                selectionSummary: Self.selectionSummary(urls: urls, tooMany: tooMany),
                source: .finderSelection,
                capturedAt: now
            )
            self.talk.frozenTarget = DesktopTalk.FrozenTarget(
                id: targetID,
                snapshot: updated,
                focusedWindow: look.focusedWindow,
                windowReference: look.window,
                question: look.question,
                finderSelection: urls,
                finderSelectionTooMany: tooMany,
                hasFinderSelection: true,
                isResolved: true
            )
        }
    }

    func takePreservedGrounding(for phrase: String) -> (DesktopTalk.FrozenTarget?, Task<Void, Never>?) {
        let effective = FollowUp.selfCorrected(FollowUp.correction(in: phrase) ?? phrase)
        let wantsCue = DeicticCue.detect(in: effective) != nil || Self.isSelectedFilesRequest(effective)
        guard let frozen = talk.frozenTarget, wantsCue else { return (nil, nil) }
        let task = talk.groundingTask
        talk.frozenTarget = nil
        talk.groundingTask = nil
        return (frozen, task)
    }

    func restorePreservedGrounding(_ preserved: (DesktopTalk.FrozenTarget?, Task<Void, Never>?)) {
        talk.frozenTarget = preserved.0
        talk.groundingTask = preserved.1
        if let pt = preserved.0?.snapshot.point { pointingAt = CGPoint(x: pt.x, y: pt.y) }
    }

    func takeFrozenFinderSelection(for front: FrontApp, on mac: HostSessionController) async -> FrozenFinderSelection {
        guard front.app.bundleID.value == "com.apple.finder" else {
            talk.clearGrounding()
            return .unavailable
        }
        if talk.frozenTarget == nil {
            switch await talk.finderSelection.selectedFiles(front, mac.accessibilityReader) {
            case .tooMany:
                return .tooMany
            case let .files(raw):
                guard raw.count <= 50 else { return .tooMany }
                let urls = raw.filter {
                    $0.isFileURL && !NamedTargetResolver.isProtectedPath($0.path(percentEncoded: false))
                }
                return urls.isEmpty ? .unavailable : .files(urls)
            }
        }
        guard let expectedID = talk.frozenTarget?.id else { return .unavailable }
        let task = talk.groundingTask
        await task?.value
        defer {
            if talk.frozenTarget?.id == expectedID {
                talk.clearGrounding()
            }
        }
        guard let frozen = talk.frozenTarget,
              frozen.id == expectedID,
              frozen.isResolved,
              frozen.snapshot.capturedAt.duration(to: .now) <= .seconds(8),
              frozen.snapshot.source == .finderSelection || frozen.hasFinderSelection,
              frozen.snapshot.bundleID == front.app.bundleID.value,
              case let .read(look) = await mac.accessibilityReader.readScreen(front, includeWindowTitle: true),
              frozen.focusedWindow == look.focusedWindow,
              frozen.windowReference == look.window,
              frozen.question == look.question
        else { return .unavailable }
        if frozen.finderSelectionTooMany { return .tooMany }
        return frozen.finderSelection.isEmpty ? .unavailable : .files(frozen.finderSelection)
    }

    func resolvePointedCandidates(
        for next: Request, phrase: String, in look: ScreenLook, on mac: HostSessionController
    ) async -> PointedLookup? {
        let pointCommands = [
            "click this", "press this", "show this", "turn on this", "turn off this",
            "scroll down here", "scroll up here"
        ]
        if let name = next.helpName, name != "this" {
            let matches = look.locatedControls.filter { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
            pointingAt = nil
            guard matches.count == 1, let item = matches.first else {
                return .refused(matches.isEmpty ? .nothingFound : .unclear)
            }
            return .matched(item)
        }
        guard next.helpName != nil || pointCommands.contains(phrase) else { return nil }
        guard mac.ask.services.preferences.pointing else {
            talk.clearGrounding()
            pointingAt = nil
            return .refused(.unclear)
        }
        if talk.frozenTarget != nil {
            return await resolveFrozenControl(for: next, in: look)
        }
        return resolveUnfrozenPoint(for: next, in: look, on: mac)
    }

    private func resolveFrozenControl(for next: Request, in look: ScreenLook) async -> PointedLookup {
        guard let expectedID = talk.frozenTarget?.id else { return .refused(.changed) }
        let task = talk.groundingTask
        await task?.value
        guard let frozen = talk.frozenTarget, frozen.id == expectedID else {
            return .refused(.changed)
        }
        talk.clearGrounding()
        pointingAt = nil
        guard frozen.isResolved,
              frozen.snapshot.capturedAt.duration(to: .now) <= .seconds(8),
              frozen.snapshot.bundleID == next.front.app.bundleID.value,
              frozen.focusedWindow == look.focusedWindow,
              frozen.windowReference == look.window,
              frozen.question == look.question,
              let element = frozen.controlElement,
              let matched = look.control(withElement: element),
              matched.name == frozen.snapshot.controlName,
              matched.kind == frozen.controlKind
        else { return .refused(.changed) }
        if let anchor = frozen.snapshot.point {
            let cgPoint = CGPoint(x: anchor.x, y: anchor.y)
            guard look.frame(of: matched)?.contains(cgPoint) == true else { return .refused(.changed) }
        }
        return .matched(matched)
    }

    private func resolveUnfrozenPoint(
        for next: Request, in look: ScreenLook, on mac: HostSessionController
    ) -> PointedLookup {
        let point: CGPoint?
        if let touch = validClientTouchAnchor(for: next.front, on: mac) {
            let local = currentHostPointer()
            if let picked = GroundingAnchorPicker.pick(
                hostPointer: local?.point ?? pointingAt.map { GroundingPoint(x: $0.x, y: $0.y) },
                hostMovedAt: local?.movedAt,
                clientTouch: touch.point,
                clientTouchedAt: touch.capturedAt,
                now: .now
            ) {
                if picked.source == .clientTouch { mac.productivity.clientTouchAnchor = nil }
                point = CGPoint(x: picked.point.x, y: picked.point.y)
            } else {
                point = pointingAt
            }
        } else {
            point = pointingAt
        }
        pointingAt = nil
        guard let point else { return .refused(.unclear) }
        let candidates = look.locatedControls.filter { look.frame(of: $0)?.contains(point) == true }
        guard candidates.count == 1, let item = candidates.first else {
            return .refused(candidates.isEmpty ? .nothingFound : .unclear)
        }
        return .matched(item)
    }

    static func findingForPointed(
        _ item: ScreenControl, phrase: String, in reading: ScreenReading, allowFieldEntry: Bool
    ) -> AskFinding {
        if phrase == "show this" { return .finger(item, .exactName) }
        if phrase == "turn on this" || phrase == "turn off this" {
            guard item.kind == .onOffSwitch else { return .finger(item, .exactName) }
            return AskFinder(model: nil).finish(phrase, with: item, method: .exactName, in: reading)
        }
        if item.kind == .onOffSwitch { return .finger(item, .exactName) }
        if item.kind == .field, !allowFieldEntry { return .finger(item, .exactName) }
        return AskFinder(model: nil).finish("press", with: item, method: .exactName, in: reading)
    }

    private func currentHostPointer() -> (point: GroundingPoint, movedAt: ContinuousClock.Instant)? {
        if let custom = talk.pointerProvider {
            return custom()
        }
        guard let first = NSScreen.screens.first else { return nil }
        let raw = NSEvent.mouseLocation
        let topOrigin = GroundingPoint(x: raw.x, y: first.frame.maxY - raw.y)
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
        let age: Duration = idle.isFinite && idle >= 0 ? .seconds(idle) : .seconds(60)
        return (topOrigin, ContinuousClock.now - age)
    }

    private func validClientTouchAnchor(
        for front: FrontApp, on mac: HostSessionController
    ) -> HostProductivityState.ClientTouchAnchor? {
        mac.freshClientTouchAnchor(for: front, sessionID: mac.activeSessionID, surfaceRevision: nil)
    }
}

extension HostSessionController {
    func findRemoteStep(
        words: String, in look: ScreenLook, front: FrontApp, sessionID: UUID, surfaceRevision: UInt64?
    ) async -> AskFinding {
        if let grounded = groundedClientFinding(
            for: words, in: look, front: front, sessionID: sessionID, surfaceRevision: surfaceRevision
        ) {
            return grounded
        }
        return await AskFinder(model: ask.services.model).find(words, in: look.reading)
    }

    func freshClientTouchAnchor(
        for front: FrontApp, sessionID: UUID?, surfaceRevision: UInt64?
    ) -> HostProductivityState.ClientTouchAnchor? {
        guard currentInputBlock == nil,
              let anchor = productivity.clientTouchAnchor,
              anchor.capturedAt.duration(to: .now) <= GroundingAnchorPicker.maxClientTouchAge,
              anchor.ownerProcessID == front.processID,
              anchor.bundleID == nil || anchor.bundleID == front.app.bundleID.value
        else { return nil }
        if let sessionID, anchor.sessionID != sessionID { return nil }
        if let surfaceRevision, anchor.surfaceRevision != surfaceRevision { return nil }
        return anchor
    }

    func groundedClientFinding(
        for words: String,
        in look: ScreenLook,
        front: FrontApp,
        sessionID: UUID? = nil,
        surfaceRevision: UInt64? = nil
    ) -> AskFinding? {
        let phrase = words.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".? "))
        let supported = ["click this", "press this", "show this", "turn on this", "turn off this"]
        guard supported.contains(phrase) else { return nil }
        guard let anchor = freshClientTouchAnchor(
            for: front, sessionID: sessionID ?? activeSessionID, surfaceRevision: surfaceRevision
        ) else { return .unclear }
        productivity.clientTouchAnchor = nil
        let point = CGPoint(x: anchor.point.x, y: anchor.point.y)
        let matches = look.locatedControls.filter { look.frame(of: $0)?.contains(point) == true }
        guard !matches.isEmpty else { return .nothing }
        if matches.count > 1 { return .choose(Array(matches.prefix(AskFinder.mostChoices)), .exactName) }
        return DesktopAsk.findingForPointed(matches[0], phrase: phrase, in: look.reading, allowFieldEntry: true)
    }
}
