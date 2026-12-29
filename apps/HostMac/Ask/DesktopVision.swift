import AccessibilityReader
import CoreGraphics
import Foundation
import Observation
import VetroLocalModel

@MainActor
@Observable
final class DesktopVision {
    private let enabled: Bool
    private let model: OfflineVision
    private var transfer: Task<Void, Never>?
    private var generation = UUID()
    private(set) var progress: Int?
    private(set) var failure: String?
    private(set) var saved: Int64 = 0
    private(set) var installed = false
    private(set) var damaged = false
    var available: Bool { installed && !busy && !damaged }
    var busy: Bool { transfer != nil }
    var size: String { ByteCountFormatter.string(fromByteCount: model.files.bytes, countStyle: .file) }

    init(enabled: Bool, folder: URL? = nil) {
        self.enabled = enabled
        model = folder.map { OfflineVision(folder: $0) } ?? OfflineVision()
        refresh()
    }

    func download() {
        guard enabled, !installed, !damaged, !busy else { return }
        failure = nil
        let id = generation
        progress = Int(saved * 100 / model.files.bytes)
        transfer = Task { [self] in
            defer { refresh() }
            do {
                try await model.install { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.generation == id else { return }
                        self.progress = max(self.progress ?? 0, value)
                    }
                }
            } catch ModelError.space {
                failure = "Free \(size) on this Mac and try again."
            } catch ModelError.invalidFile {
                failure = "Verification failed. Discard the files and download them again."
            } catch {
                if !Task.isCancelled { failure = "Download interrupted. Check your connection and resume." }
            }
        }
    }

    func pause() { transfer?.cancel() }

    func remove() {
        guard enabled, !busy else { return }
        failure = nil
        transfer = Task {
            defer { refresh() }
            do { try await model.remove() } catch { failure = "Couldn’t remove the vision model." }
        }
    }

    private func refresh() {
        generation = UUID()
        installed = enabled && model.files.installed
        saved = enabled ? model.files.saved : 0
        damaged = enabled && model.files.damaged
        progress = nil
        transfer = nil
    }

    func unload() { Task { await model.unload() } }

    func shutdown() async {
        pause()
        await model.shutdown()
        await transfer?.value
    }

    var generate: DesktopExplanation.Generate {
        { [model] source, question, update in
            guard case let .image(image) = source else { throw ModelError.inference }
            try await model.answer(image, question: question, update: update)
        }
    }

    func locate(_ name: String, in picture: CGImage) async throws -> CGRect? {
        guard available else { throw ModelError.invalidFile }
        return try await model.locate(name, in: picture)
    }

    nonisolated static func subject(_ text: String) -> String? {
        let verb = /^(?:point to|find|show(?: me)?|locate|highlight|where(?: is|['’]s)) +(?:(?:the|an?) +)?/
        let object = /^(?:picture|photo|image|icon) of (?:a |an |the )?/
        let place = /[ ]+(?:in|on) (?:this|the|my) (?:picture|photo|image|screenshot)$/
        guard let prefix = text.prefixMatch(of: verb.ignoresCase()) else { return nil }
        let target = text[prefix.range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: ".?! "))
        let name = target.replacing(place.ignoresCase(), with: "")
            .replacing(object.ignoresCase(), with: "")
            .replacing(/[ ]+icon$/.ignoresCase(), with: "")
            .trimmingCharacters(in: .whitespaces)
        guard name != target, !name.isEmpty else { return nil }
        return name
    }
}

extension DesktopAsk {
    func visionChoice(on mac: HostSessionController) -> DesktopExplanation.Input? {
        guard currentMode == .read, case .readConsent = phase, let request,
              mac.ask.services.assistant.vision.available, !mac.ask.services.link.isPending,
              mac.screenRecordingChecker.isScreenRecordingGranted(),
              DesktopReading.permitsSuggestion(request.words) else { return nil }
        return request.visualSearch || DesktopVision.subject(request.words) != nil ? .locate : .vision
    }

    func locate(
        _ source: DesktopExplanation.Source,
        for current: Request,
        on mac: HostSessionController,
        while valid: @escaping @Sendable () -> Bool
    ) async {
        guard case let .image(image) = source, let scan = current.inspection, let frame = scan.imageArea,
              canContinue(current, on: mac), valid() else { return }
        let name = current.visualSearch ? current.words : DesktopVision.subject(current.words)
        guard let name, !name.isEmpty else {
            explanation = .failed
            return
        }
        let vision = mac.ask.services.assistant.vision
        do {
            let region = try await vision.locate(name, in: image)
            guard !Task.isCancelled, canContinue(current, on: mac), explanation?.isWriting == true else { return }
            let same = await imageStillCurrent(scan, for: current, on: mac, while: valid)
            guard !Task.isCancelled, canContinue(current, on: mac), explanation?.isWriting == true else { return }
            guard same, valid(), vision.available, !mac.ask.services.link.isPending else { return finish(.changed) }
            explanation = .location(name, region.map { box in
                CGRect(
                    x: frame.minX + box.minX * frame.width,
                    y: frame.minY + box.minY * frame.height,
                    width: box.width * frame.width,
                    height: box.height * frame.height
                )
            })
        } catch {
            guard !Task.isCancelled, canContinue(current, on: mac), explanation?.isWriting == true else { return }
            guard valid(), !mac.ask.services.link.isPending else { return finish(.changed) }
            explanation = .failed
        }
    }

    func imageStillCurrent(
        _ scan: WindowInspection,
        for current: Request,
        on mac: HostSessionController,
        while valid: @escaping @Sendable () -> Bool
    ) async -> Bool {
        guard valid(), let now = await mac.accessibilityReader.inspectWindow(
            current.front, readingText: false, previewing: true, continuing: scan, while: valid
        ) else { return false }
        return now.complete && now.sameWindow(as: scan) && now.imageArea == scan.imageArea && valid()
    }

    func highlightLocation(on mac: HostSessionController) async {
        guard case let .location(name, frame?) = explanation, let request, let scan = request.inspection,
              canContinue(request, on: mac) else { return }
        let valid = request.permission(on: mac, image: true)
        let same = await imageStillCurrent(scan, for: request, on: mac, while: valid)
        guard !Task.isCancelled, canContinue(request, on: mac), explanation == .location(name, frame) else { return }
        guard same, valid(), !mac.ask.services.link.isPending else { return finish(.changed) }
        mac.ask.services.panel.mark(frame)
    }
}
