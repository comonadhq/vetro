import AskEngine
import Foundation
import Observation
import VetroLocalModel

enum AskProvider: String, CaseIterable {
    case exact, builtIn, downloaded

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
    private let local = LocalControlModel()
    private var transfer: Task<Void, Never>?
    private(set) var provider: AskProvider
    private(set) var readsButtons: Bool
    private(set) var showOnly: Bool
    private(set) var hasDownload: Bool
    private(set) var hasFile: Bool
    private(set) var progress: Int?
    private(set) var failure: String?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        let found = defaults != nil && ModelDownload().installed
        hasDownload = found
        hasFile = defaults != nil && ModelDownload().exists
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
        if next != .downloaded {
            Task { await local.unload() }
        }
    }

    func setReadsButtons(_ value: Bool) {
        readsButtons = value
        defaults?.set(value, forKey: Self.readKey)
    }

    func setShowOnly(_ value: Bool) {
        showOnly = value
        defaults?.set(value, forKey: Self.showKey)
    }

    func download() {
        guard transfer == nil, !hasDownload else { return }
        failure = nil
        progress = 0
        transfer = Task { [self] in
            defer {
                hasFile = ModelDownload().exists
                hasDownload = ModelDownload().installed
                transfer = nil
                progress = nil
            }
            do {
                try await local.install { [weak self] percent in
                    Task { @MainActor in
                        guard let self, let old = self.progress, old < percent else { return }
                        self.progress = percent
                    }
                }
            } catch ModelError.space {
                failure = "Free up at least \(Self.downloadSize) on the Mac and try again."
            } catch {
                if !Task.isCancelled {
                    failure = "The download did not finish or failed verification. Try again."
                }
            }
        }
    }

    func cancel() {
        transfer?.cancel()
    }

    func remove() {
        guard transfer == nil else { return }
        failure = nil
        if provider == .downloaded { select(.exact) }
        hasDownload = false
        transfer = Task {
            do {
                try await local.remove()
            } catch {
                failure = "The Mac could not remove the model."
            }
            hasFile = ModelDownload().exists
            hasDownload = ModelDownload().installed
            transfer = nil
        }
    }
}

private struct DownloadedAskModel: AskModel {
    let local: LocalControlModel
    let state = AskModelState.ready

    func pick(from names: [String], for request: String, in app: String) async throws(AskModelFailure) -> String? {
        do {
            return try await local.pick(from: names, for: request, in: app)
        } catch ModelError.tooLong {
            throw .tooLong
        } catch {
            throw .failed
        }
    }
}
