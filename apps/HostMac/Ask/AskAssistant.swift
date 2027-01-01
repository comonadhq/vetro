import AskEngine
import Foundation
import Observation
import VetroLocalModel

enum AskProvider: String, CaseIterable {
    case exact, builtIn, downloaded

    var canPlanAndExplain: Bool { self != .exact }

    var title: String {
        switch self {
        case .exact: "Exact names only"
        case .builtIn: "Apple Intelligence"
        case .downloaded: "Qwen 3 · 4B"
        }
    }
}

@MainActor
@Observable
final class AskAssistant {
    static let downloadSize = ByteCountFormatter.string(fromByteCount: ModelDownload.bytes, countStyle: .file)
    private static let providerKey = "uk.co.comonad.vetro.host.askProvider"
    private static let readKey = "uk.co.comonad.vetro.host.askReadButtons"
    private static let showKey = "uk.co.comonad.vetro.host.askShowOnly"

    private let defaults: UserDefaults?
    private let local: LocalControlModel
    let updates: DesktopModelUpdates
    let vision: DesktopVision
    private var askEnabled = false
    private var transfer: Task<Void, Never>?
    private var transferID: UUID?
    private(set) var provider: AskProvider
    private(set) var readsButtons: Bool
    private(set) var showOnly: Bool
    private(set) var hasDownload: Bool
    private(set) var hasFile: Bool
    private(set) var savedBytes: Int64
    private(set) var progress: Int?
    private(set) var failure: String?
    private var preparing: Task<Void, Never>?
    private var isPrepared = false

    init(defaults: UserDefaults?, vision: DesktopVision? = nil) {
        self.defaults = defaults
        self.vision = vision ?? DesktopVision(enabled: defaults != nil)
        let local = LocalControlModel()
        self.local = local
        updates = DesktopModelUpdates(defaults: defaults) { try await local.checkForUpdate() }
        let found = defaults != nil && ModelDownload().installed
        hasDownload = found
        hasFile = defaults != nil && ModelDownload().exists
        savedBytes = defaults == nil ? 0 : ModelDownload().savedBytes
        let saved = defaults?.string(forKey: Self.providerKey).flatMap(AskProvider.init(rawValue:)) ?? .exact
        provider = saved == .downloaded && !found ? .exact : saved
        readsButtons = defaults?.bool(forKey: Self.readKey) ?? false
        showOnly = defaults?.bool(forKey: Self.showKey) ?? false
    }

    var availability: String {
        switch provider {
        case .exact: "Use the name you see on the screen."
        case .downloaded: "The model runs on this Mac. Check each suggestion."
        case .builtIn:
            switch BuiltInAskModel().state {
            case .ready: "Apple Intelligence is ready on this Mac."
            case .notOnThisMac: "This Mac supports exact names and the downloadable model."
            case .turnedOff: "Turn on Apple Intelligence in System Settings, or use exact names."
            case .otherLanguage, .notReady: "Apple Intelligence is unavailable. Exact names still work."
            }
        }
    }

    var model: (any AskModel)? {
        switch provider {
        case .exact: nil
        case .builtIn: BuiltInAskModel()
        case .downloaded: hasDownload ? DownloadedAskModel(local: local) : nil
        }
    }

    func select(_ next: AskProvider) {
        guard next != .downloaded || hasDownload else { return }
        provider = next
        defaults?.set(next.rawValue, forKey: Self.providerKey)
        if next != .downloaded { unload() }
    }

    func prepare(hasRoom: Bool = ModelRoom.isFree) {
        guard preparing == nil, let model, Self.preparesEarly(
            provider, isOn: askEnabled, hasRoom: hasRoom, isPrepared: isPrepared
        ) else { return }
        preparing = Task { [weak self] in
            let isReady = await Self.warmUp(model)
            guard !Task.isCancelled, let self else { return }
            self.isPrepared = isReady
            self.preparing = nil
        }
    }

    static func preparesEarly(_ provider: AskProvider, isOn: Bool, hasRoom: Bool, isPrepared: Bool) -> Bool {
        provider == .downloaded && isOn && hasRoom && !isPrepared
    }

    static func warmUp(_ model: any AskModel) async -> Bool {
        let names = ["Delete (button)", "Search (field)", "Today (button)", "Next Month (button)"]
        do throws(AskModelFailure) {
            _ = try await model.pick(from: names, for: "Go back to today's date", in: "Calendar")
            return true
        } catch {
            return false
        }
    }

    private func unload() {
        preparing?.cancel()
        preparing = nil
        isPrepared = false
        Task { await local.unload() }
    }

    func setReadsButtons(_ value: Bool) {
        readsButtons = value
        defaults?.set(value, forKey: Self.readKey)
    }

    func setShowOnly(_ value: Bool) {
        showOnly = value
        defaults?.set(value, forKey: Self.showKey)
    }

    func setActive(_ enabled: Bool) {
        askEnabled = enabled
        updates.monitor(enabled && hasDownload)
        if !enabled {
            vision.unload()
            unload()
        }
    }

    func download(update: ModelRelease? = nil) {
        guard transfer == nil, hasDownload == (update != nil),
              update == nil || (askEnabled && update == updates.available) else { return }
        updates.cancelCheck()
        let size = update?.bytes ?? ModelDownload.bytes
        let saved = update == nil ? savedBytes : updates.saved
        failure = nil
        let id = UUID()
        transferID = id
        progress = Int(saved * 100 / size)
        transfer = Task { [self] in
            defer {
                refreshFiles()
                transfer = nil
                transferID = nil
                progress = nil
            }
            do {
                let report: @Sendable (Int) -> Void = { [weak self] percent in
                    Task { @MainActor in
                        guard let self, self.transferID == id else { return }
                        self.progress = percent
                    }
                }
                if let update {
                    try await local.update(to: update, progress: report)
                    isPrepared = false
                } else {
                    try await local.install(progress: report)
                }
                updates.installed()
            } catch ModelError.space {
                let needed = ByteCountFormatter.string(
                    fromByteCount: size - saved,
                    countStyle: .file
                )
                failure = "Make sure the Mac has \(needed) free and try again."
            } catch ModelError.invalidFile {
                failure = update == nil ? "The file failed verification. Download a fresh copy."
                    : "The update failed verification. Your previous model is still in place."
            } catch {
                if !Task.isCancelled {
                    failure = ModelDownload().savedBytes > 0 || ModelDownload.updateBytes > 0
                        ? "The transfer stopped. Resume when the Mac is online."
                        : "The download did not finish. Check the connection and try again."
                }
            }
        }
    }

    func cancel() {
        transfer?.cancel()
    }

    func shutdown() async {
        askEnabled = false
        updates.monitor(false)
        preparing?.cancel()
        cancel()
        await vision.shutdown()
        await local.shutdown()
        await transfer?.value
    }

    private func refreshFiles() {
        let file = ModelDownload()
        updates.refresh()
        let changed = file.installed != hasDownload
        hasFile = file.exists
        hasDownload = file.installed
        savedBytes = file.savedBytes
        if changed { setActive(askEnabled) }
    }

    func discardUpdate() {
        guard transfer == nil else { return }
        transfer = Task {
            do {
                try await local.discardUpdate()
                failure = nil
            } catch { failure = "Couldn’t discard the paused update." }
            refreshFiles()
            transfer = nil
        }
    }

    var savedSize: String {
        ByteCountFormatter.string(fromByteCount: savedBytes, countStyle: .file)
    }

    func remove() {
        guard transfer == nil else { return }
        failure = nil
        if provider == .downloaded { select(.exact) }
        updates.monitor(false)
        updates.installed()
        hasDownload = false
        transfer = Task {
            do {
                try await local.remove()
            } catch {
                failure = "The Mac could not remove the model."
            }
            refreshFiles()
            transfer = nil
        }
    }
}

extension AskAssistant {
    var explanationGenerator: DesktopExplanation.Generate? {
        switch provider {
        case .exact: return nil
        case .builtIn: return DesktopExplanation.generate
        case .downloaded:
            guard hasDownload else { return nil }
            return { [local] source, question, update in
                guard case let .text(text) = source else { throw ModelError.inference }
                try await local.explain(text: text, question: question, update: update)
            }
        }
    }
}

private struct DownloadedAskModel: DesktopPlanner {
    let local: LocalControlModel
    let state = AskModelState.ready

    func steps(for goal: String, options: [String]) async throws -> [String] {
        try await local.steps(for: goal, options: options)
    }

    func pick(from names: [String], for request: String, in app: String) async throws(AskModelFailure) -> String? {
        try await select(.control, from: names, for: request, in: app)
    }

    func select(
        _ purpose: AskSelection,
        from names: [String],
        for request: String,
        in app: String
    ) async throws(AskModelFailure) -> String? {
        let task: SelectionTask = switch purpose {
        case .control: .control
        case .plan: .plan
        case .evidence: .evidence
        }
        do {
            return try await local.pick(from: names, for: request, in: app, task: task)
        } catch ModelError.tooLong {
            throw .tooLong
        } catch {
            throw .failed
        }
    }
}
