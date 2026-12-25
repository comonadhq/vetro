import Foundation
import Synchronization

struct HostKeyMark: Sendable {
    static let key = "uk.co.comonad.vetro.host.identity.wasMade"

    private enum Storage: @unchecked Sendable {
        case userDefaults(UserDefaults)
        case inMemory(Memory)
    }

    private final class Memory: Sendable {
        let isSet = Mutex(false)
    }

    private let storage: Storage

    init(defaults: UserDefaults) {
        storage = .userDefaults(defaults)
    }

    private init(memory: Memory) {
        storage = .inMemory(memory)
    }

    static func inMemory() -> HostKeyMark {
        HostKeyMark(memory: Memory())
    }

    var isSet: Bool {
        switch storage {
        case let .userDefaults(defaults): defaults.bool(forKey: Self.key)
        case let .inMemory(memory): memory.isSet.withLock { $0 }
        }
    }

    func set() {
        switch storage {
        case let .userDefaults(defaults): defaults.set(true, forKey: Self.key)
        case let .inMemory(memory): memory.isSet.withLock { $0 = true }
        }
    }

    func remove() {
        switch storage {
        case let .userDefaults(defaults): defaults.removeObject(forKey: Self.key)
        case let .inMemory(memory): memory.isSet.withLock { $0 = false }
        }
    }
}
