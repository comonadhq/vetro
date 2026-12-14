import Foundation

struct PendingHostUpdateRelaunchResume: Codable, Equatable, Sendable {
    let recordedAtUnixSeconds: Int64
    let preferredPort: UInt16
    let restoreTokenCloudflareNamedTunnel: Bool
    let cloudflareLoopbackPort: UInt16?
    let targetVersion: String
    let targetBuild: String
}

@MainActor
struct HostUpdateRelaunchResumeStore {
    static let storageKey = "uk.co.comonad.vetro.host.updates.pendingRelaunchHosting"
    static let maxAgeSeconds: Int64 = 600

    private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    func record(_ pending: PendingHostUpdateRelaunchResume) {
        guard let defaults,
              let encoded = try? JSONEncoder().encode(pending)
        else {
            return
        }
        defaults.set(encoded, forKey: Self.storageKey)
    }

    func consumeValid(nowUnixSeconds: Int64) -> PendingHostUpdateRelaunchResume? {
        guard let defaults else {
            return nil
        }
        let rawData = defaults.data(forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.storageKey)
        guard let rawData,
              let decoded = try? JSONDecoder().decode(PendingHostUpdateRelaunchResume.self, from: rawData)
        else {
            return nil
        }
        let age = nowUnixSeconds - decoded.recordedAtUnixSeconds
        guard age >= 0, age <= Self.maxAgeSeconds else {
            return nil
        }
        return decoded
    }

    func clear() {
        defaults?.removeObject(forKey: Self.storageKey)
    }
}
