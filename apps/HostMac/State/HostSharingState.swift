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
    var localNetwork = HostLocalNetwork.unknown
    var sessionEndAction: SessionEndAction
    var startsWithBlackScreens: Bool
    var staysAwake: Bool
    var hasOfferedToStayAwake: Bool
    var setup: HostSetupState
    var screen = HostScreenAccess.notChecked
    var screenCheck = HostScreenCheck.idle
    var screenCheckTurn: UInt64 = 0
    var screenPictureCount: UInt64 = 0
    var screenServices = HostScreenServices()

    init(settings: HostSharingSettings) {
        self.settings = settings
        wish = settings.wish
        sessionEndAction = settings.sessionEndAction
        startsWithBlackScreens = settings.startsWithBlackScreens
        staysAwake = settings.staysAwake
        hasOfferedToStayAwake = settings.hasOfferedToStayAwake
        setup = HostSetupState(settings: settings)
    }
}

enum HostReturnPlace: String, Equatable, Sendable {
    case pairDevice
    case permissions
}

struct HostSharingSettings: Sendable {
    static let wishKey = "uk.co.comonad.vetro.host.sharing.wish"
    static let isViewOnlyKey = "uk.co.comonad.vetro.host.viewOnly.isWanted"
    static let isTunnelOffKey = "uk.co.comonad.vetro.host.cloudflare.isTunnelOff"
    static let sessionEndActionKey = "uk.co.comonad.vetro.host.sessionEnd.action"
    static let startsWithBlackScreensKey = "uk.co.comonad.vetro.host.blackScreens.startsWithSession"
    static let returnPlaceKey = "uk.co.comonad.vetro.host.returnPlaceAtLaunch"
    static let setupProgressKey = "uk.co.comonad.vetro.host.setup.progress"
    static let skippedPermissionsKey = "uk.co.comonad.vetro.host.setup.skippedPermissions"
    static let screenAnswerKey = "uk.co.comonad.vetro.host.screenRecording.answer"
    static let isScreenCheckDueKey = "uk.co.comonad.vetro.host.screenRecording.isCheckDue"
    static let hasAskedForScreenKey = "uk.co.comonad.vetro.host.screenRecording.hasAsked"
    static let staysAwakeKey = "uk.co.comonad.vetro.host.staysAwake.isWanted"
    static let hasOfferedToStayAwakeKey = "uk.co.comonad.vetro.host.staysAwake.hasOffered"

    private struct Values {
        var texts: [String: String] = [:]
        var flags: Set<String> = []
        var lists: [String: [String]] = [:]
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
        let settings = Self(memory: Memory())
        settings.setWish(wish)
        return settings
    }

    var wish: SharingWish {
        text(Self.wishKey).flatMap(SharingWish.init(rawValue:)) ?? .notSet
    }

    func setWish(_ wish: SharingWish) {
        save(wish.rawValue, Self.wishKey)
    }

    var isTunnelOff: Bool {
        flag(Self.isTunnelOffKey)
    }

    func setIsTunnelOff(_ isTunnelOff: Bool) {
        save(isTunnelOff, Self.isTunnelOffKey)
    }

    var sessionEndAction: SessionEndAction {
        text(Self.sessionEndActionKey).flatMap(SessionEndAction.init(rawValue:)) ?? .nothing
    }

    func setSessionEndAction(_ action: SessionEndAction) {
        save(action.rawValue, Self.sessionEndActionKey)
    }

    var startsWithBlackScreens: Bool {
        flag(Self.startsWithBlackScreensKey)
    }

    func setStartsWithBlackScreens(_ isOn: Bool) {
        save(isOn, Self.startsWithBlackScreensKey)
    }

    var returnPlace: HostReturnPlace? {
        text(Self.returnPlaceKey).flatMap(HostReturnPlace.init(rawValue:))
    }

    func setReturnPlace(_ place: HostReturnPlace?) {
        save(place?.rawValue, Self.returnPlaceKey)
    }

    var isViewOnly: Bool {
        flag(Self.isViewOnlyKey)
    }

    func setIsViewOnly(_ isViewOnly: Bool) {
        save(isViewOnly, Self.isViewOnlyKey)
    }

    var setupProgress: HostSetupProgress? {
        text(Self.setupProgressKey).flatMap(HostSetupProgress.init(rawValue:))
    }

    func setSetupProgress(_ progress: HostSetupProgress) {
        save(progress.rawValue, Self.setupProgressKey)
    }

    var skippedPermissions: Set<HostPermission> {
        Set(list(Self.skippedPermissionsKey).compactMap(HostPermission.init(rawValue:)))
    }

    func setSkippedPermissions(_ permissions: Set<HostPermission>) {
        save(permissions.map(\.rawValue).sorted(), Self.skippedPermissionsKey)
    }

    var hasAskedForScreen: Bool {
        flag(Self.hasAskedForScreenKey)
    }

    func setHasAskedForScreen(_ hasAsked: Bool) {
        save(hasAsked, Self.hasAskedForScreenKey)
    }

    var isScreenCheckDue: Bool {
        flag(Self.isScreenCheckDueKey)
    }

    func setIsScreenCheckDue(_ isDue: Bool) {
        save(isDue, Self.isScreenCheckDueKey)
    }

    var screenAnswer: SavedScreenAnswer? {
        text(Self.screenAnswerKey)
            .flatMap { try? JSONDecoder().decode(SavedScreenAnswer.self, from: Data($0.utf8)) }
    }

    func setScreenAnswer(_ answer: SavedScreenAnswer?) {
        let text = answer.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(bytes: $0, encoding: .utf8) }
        save(text, Self.screenAnswerKey)
    }

    var staysAwake: Bool {
        flag(Self.staysAwakeKey)
    }

    func setStaysAwake(_ staysAwake: Bool) {
        save(staysAwake, Self.staysAwakeKey)
    }

    var hasOfferedToStayAwake: Bool {
        flag(Self.hasOfferedToStayAwakeKey)
    }

    func setHasOfferedToStayAwake(_ hasOffered: Bool) {
        save(hasOffered, Self.hasOfferedToStayAwakeKey)
    }
}

private extension HostSharingSettings {
    func text(_ key: String) -> String? {
        switch storage {
        case let .userDefaults(defaults): defaults.string(forKey: key)
        case let .inMemory(memory): memory.values.withLock { $0.texts[key] }
        }
    }

    func save(_ text: String?, _ key: String) {
        switch storage {
        case let .userDefaults(defaults): defaults.set(text, forKey: key)
        case let .inMemory(memory): memory.values.withLock { $0.texts[key] = text }
        }
    }

    func flag(_ key: String) -> Bool {
        switch storage {
        case let .userDefaults(defaults): defaults.bool(forKey: key)
        case let .inMemory(memory): memory.values.withLock { $0.flags.contains(key) }
        }
    }

    func save(_ flag: Bool, _ key: String) {
        switch storage {
        case let .userDefaults(defaults):
            defaults.set(flag, forKey: key)
        case let .inMemory(memory):
            memory.values.withLock { values in
                if flag {
                    values.flags.insert(key)
                } else {
                    values.flags.remove(key)
                }
            }
        }
    }

    func list(_ key: String) -> [String] {
        switch storage {
        case let .userDefaults(defaults): defaults.stringArray(forKey: key) ?? []
        case let .inMemory(memory): memory.values.withLock { $0.lists[key] ?? [] }
        }
    }

    func save(_ list: [String], _ key: String) {
        switch storage {
        case let .userDefaults(defaults): defaults.set(list, forKey: key)
        case let .inMemory(memory): memory.values.withLock { $0.lists[key] = list }
        }
    }
}
