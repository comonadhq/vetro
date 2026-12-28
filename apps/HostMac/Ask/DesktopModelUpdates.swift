import Foundation
import Observation
import VetroLocalModel

@MainActor
@Observable
final class DesktopModelUpdates {
    typealias Lookup = @Sendable () async throws -> ModelRelease?
    private static let key = "uk.co.comonad.vetro.host.modelUpdates"
    private let defaults: UserDefaults?
    private let lookup: Lookup
    private var schedule: Task<Void, Never>?
    private var check: Task<Void, Never>?
    private var eligible = false
    private(set) var automatic: Bool
    private(set) var offer: ModelRelease?
    private(set) var paused: ModelRelease?
    private(set) var saved: Int64 = 0
    private(set) var message = "Check Hugging Face for new versions. Downloads need your approval."
    var checking: Bool { check != nil }
    var available: ModelRelease? { paused ?? offer }

    init(defaults: UserDefaults?, lookup: @escaping Lookup) {
        self.defaults = defaults
        self.lookup = lookup
        automatic = defaults?.bool(forKey: Self.key) ?? false
        if defaults != nil { refresh() }
    }

    func refresh() {
        paused = ModelDownload.pendingUpdate
        saved = ModelDownload.updateBytes
    }

    func enable(_ value: Bool) {
        automatic = value
        defaults?.set(value, forKey: Self.key)
        monitor(eligible)
    }

    func monitor(_ enabled: Bool) {
        eligible = enabled
        schedule?.cancel()
        schedule = nil
        cancelCheck()
        guard enabled, automatic else { return }
        schedule = Task { [weak self] in
            repeat {
                guard !Task.isCancelled, self != nil else { return }
                self?.checkNow()
            } while await (try? Task.sleep(for: .seconds(86400))) != nil
        }
    }

    func cancelCheck() {
        check?.cancel()
        check = nil
    }

    func checkNow() {
        guard eligible, check == nil, paused == nil else { return }
        check = Task { [weak self, lookup] in
            do {
                let result = try await lookup()
                guard !Task.isCancelled, let self else { return }
                self.offer = result
                self.message = result == nil
                    ? "Up to date as of \(Date.now.formatted())." : "A new version is available."
            } catch {
                guard !Task.isCancelled else { return }
                self?.message = "Couldn’t check for updates. The current model still works offline."
            }
            self?.check = nil
        }
    }

    func installed() {
        cancelCheck()
        offer = nil
        message = "Verified on this Mac. Downloads need your approval."
    }
}
