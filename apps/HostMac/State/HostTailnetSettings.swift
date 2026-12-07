import Foundation
import Synchronization
import TransportCore

private final class InMemoryTailnetDefaults: Sendable {
    private struct State {
        var hasStoredSignIn = false
        var nodeNameRawValue: String?
    }

    private let state = Mutex(State())

    var hasStoredSignIn: Bool {
        state.withLock { $0.hasStoredSignIn }
    }

    func setHasStoredSignIn(_ hasStoredSignIn: Bool) {
        state.withLock { $0.hasStoredSignIn = hasStoredSignIn }
    }

    var nodeNameRawValue: String? {
        state.withLock { $0.nodeNameRawValue }
    }

    func setNodeNameRawValue(_ rawValue: String) {
        state.withLock { $0.nodeNameRawValue = rawValue }
    }
}

struct HostTailnetSettings {
    static let hasStoredSignInKey = "uk.co.comonad.vetro.host.tailnet.hasStoredSignIn"
    static let nodeNameKey = "uk.co.comonad.vetro.host.tailnet.nodeName"

    private enum Storage {
        case userDefaults(UserDefaults)
        case inMemory(InMemoryTailnetDefaults)
    }

    private let storage: Storage

    init(defaults: UserDefaults) {
        storage = .userDefaults(defaults)
    }

    private init(memory: InMemoryTailnetDefaults) {
        storage = .inMemory(memory)
    }

    static func inMemory() -> Self {
        Self(memory: InMemoryTailnetDefaults())
    }

    var hasStoredSignIn: Bool {
        switch storage {
        case let .userDefaults(defaults):
            defaults.bool(forKey: Self.hasStoredSignInKey)
        case let .inMemory(memory):
            memory.hasStoredSignIn
        }
    }

    func setHasStoredSignIn(_ hasStoredSignIn: Bool) {
        switch storage {
        case let .userDefaults(defaults):
            defaults.set(hasStoredSignIn, forKey: Self.hasStoredSignInKey)
        case let .inMemory(memory):
            memory.setHasStoredSignIn(hasStoredSignIn)
        }
    }

    var nodeName: TailnetNodeName? {
        let rawValue: String? = switch storage {
        case let .userDefaults(defaults):
            defaults.string(forKey: Self.nodeNameKey)
        case let .inMemory(memory):
            memory.nodeNameRawValue
        }
        return rawValue.flatMap { try? TailnetNodeName(validating: $0) }
    }

    func setNodeName(_ name: TailnetNodeName) {
        switch storage {
        case let .userDefaults(defaults):
            defaults.set(name.rawValue, forKey: Self.nodeNameKey)
        case let .inMemory(memory):
            memory.setNodeNameRawValue(name.rawValue)
        }
    }
}
