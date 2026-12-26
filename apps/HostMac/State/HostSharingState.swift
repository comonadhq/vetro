import Foundation
import Synchronization

enum SharingWish: String, Equatable, Sendable {
    case notSet
    case on
    case off
}

enum SharingSetupWork: Hashable, Sendable {
    case pairing
    case remoteAccess
    case updateResume
}

enum PairedDeviceList: Equatable, Sendable {
    case unread
    case unreadable
    case savedByANewerVersion
    case keyMissing
    case loaded(count: Int)

    var isReadable: Bool {
        switch self {
        case .loaded: true
        case .unread, .unreadable, .savedByANewerVersion, .keyMissing: false
        }
    }
}

enum SharingGoal: Equatable, Sendable {
    case listen
    case keep
    case stop
}

struct SharingGoalInput: Equatable, Sendable {
    var wish: SharingWish
    var devices: PairedDeviceList
    var setupWork: Set<SharingSetupWork> = []
    var hasSession = false
    var hasTemporaryTunnel = false
}

func sharingGoal(for input: SharingGoalInput) -> SharingGoal {
    switch input.wish {
    case .off:
        return .stop
    case .notSet:
        return input.setupWork.contains(.updateResume) ? .listen : .stop
    case .on:
        break
    }
    if input.hasSession || input.hasTemporaryTunnel || !input.setupWork.isEmpty {
        return .listen
    }
    return switch input.devices {
    case .unread, .unreadable, .savedByANewerVersion, .keyMissing: .keep
    case .loaded(count: 0): .stop
    case .loaded: .listen
    }
}

struct HostSharingState {
    let settings: HostSharingSettings
    var wish: SharingWish
    var isManaged = false
    var setupWork: Set<SharingSetupWork> = []
    var devices = PairedDeviceList.unread
    var isStarting = false
    var hasNetwork = true
    var hasAskedForScreenRecording = false
    var sessionEndAction: SessionEndAction
    var startsWithBlackScreens: Bool

    init(settings: HostSharingSettings) {
        self.settings = settings
        wish = settings.wish
        sessionEndAction = settings.sessionEndAction
        startsWithBlackScreens = settings.startsWithBlackScreens
    }
}

struct HostSharingSettings: Sendable {
    static let wishKey = "uk.co.comonad.vetro.host.sharing.wish"
    static let isViewOnlyKey = "uk.co.comonad.vetro.host.viewOnly.isWanted"
    static let isTunnelOffKey = "uk.co.comonad.vetro.host.cloudflare.isTunnelOff"
    static let sessionEndActionKey = "uk.co.comonad.vetro.host.sessionEnd.action"
    static let startsWithBlackScreensKey = "uk.co.comonad.vetro.host.blackScreens.startsWithSession"
    static let returnsToPairDeviceKey = "uk.co.comonad.vetro.host.pairDevice.returnsAtLaunch"

    private struct Values {
        var wish = SharingWish.notSet
        var isViewOnly = false
        var isTunnelOff = false
        var returnsToPairDevice = false
        var sessionEndAction = SessionEndAction.nothing
        var startsWithBlackScreens = false
    }

    private final class Memory: Sendable {
        let values = Mutex(Values())
    }

    private enum Storage: @unchecked Sendable {
        case userDefaults(UserDefaults)
        case inMemory(Memory)
    }

    private let storage: Storage

    init(defaults: UserDefaults) {
        storage = .userDefaults(defaults)
    }

    private init(memory: Memory) {
        storage = .inMemory(memory)
    }

    static func inMemory(wish: SharingWish = .notSet) -> Self {
        let memory = Memory()
        memory.values.withLock { $0.wish = wish }
        return Self(memory: memory)
    }

    var wish: SharingWish {
        switch storage {
        case let .userDefaults(defaults):
            defaults.string(forKey: Self.wishKey).flatMap(SharingWish.init(rawValue:)) ?? .notSet
        case let .inMemory(memory):
            memory.values.withLock { $0.wish }
        }
    }

    func setWish(_ wish: SharingWish) {
        switch storage {
        case let .userDefaults(defaults):
            defaults.set(wish.rawValue, forKey: Self.wishKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.wish = wish }
        }
    }

    var isTunnelOff: Bool {
        switch storage {
        case let .userDefaults(defaults):
            defaults.bool(forKey: Self.isTunnelOffKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.isTunnelOff }
        }
    }

    func setIsTunnelOff(_ isTunnelOff: Bool) {
        switch storage {
        case let .userDefaults(defaults):
            defaults.set(isTunnelOff, forKey: Self.isTunnelOffKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.isTunnelOff = isTunnelOff }
        }
    }

    var sessionEndAction: SessionEndAction {
        switch storage {
        case let .userDefaults(defaults):
            defaults.string(forKey: Self.sessionEndActionKey).flatMap(SessionEndAction.init(rawValue:)) ?? .nothing
        case let .inMemory(memory):
            memory.values.withLock { $0.sessionEndAction }
        }
    }

    func setSessionEndAction(_ action: SessionEndAction) {
        switch storage {
        case let .userDefaults(defaults):
            defaults.set(action.rawValue, forKey: Self.sessionEndActionKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.sessionEndAction = action }
        }
    }

    var startsWithBlackScreens: Bool {
        switch storage {
        case let .userDefaults(defaults):
            defaults.bool(forKey: Self.startsWithBlackScreensKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.startsWithBlackScreens }
        }
    }

    func setStartsWithBlackScreens(_ isOn: Bool) {
        switch storage {
        case let .userDefaults(defaults):
            defaults.set(isOn, forKey: Self.startsWithBlackScreensKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.startsWithBlackScreens = isOn }
        }
    }

    var returnsToPairDevice: Bool {
        switch storage {
        case let .userDefaults(defaults):
            defaults.bool(forKey: Self.returnsToPairDeviceKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.returnsToPairDevice }
        }
    }

    func setReturnsToPairDevice(_ returnsToPairDevice: Bool) {
        switch storage {
        case let .userDefaults(defaults):
            defaults.set(returnsToPairDevice, forKey: Self.returnsToPairDeviceKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.returnsToPairDevice = returnsToPairDevice }
        }
    }

    var isViewOnly: Bool {
        switch storage {
        case let .userDefaults(defaults):
            defaults.bool(forKey: Self.isViewOnlyKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.isViewOnly }
        }
    }

    func setIsViewOnly(_ isViewOnly: Bool) {
        switch storage {
        case let .userDefaults(defaults):
            defaults.set(isViewOnly, forKey: Self.isViewOnlyKey)
        case let .inMemory(memory):
            memory.values.withLock { $0.isViewOnly = isViewOnly }
        }
    }
}
