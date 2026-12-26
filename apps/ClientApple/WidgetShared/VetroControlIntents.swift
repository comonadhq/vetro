import AppIntents
import Foundation
import Synchronization

enum HostPowerControlAction: String, AppEnum, Equatable, Hashable, Sendable {
    case lock
    case sleep

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Power Action")
    static let caseDisplayRepresentations: [HostPowerControlAction: DisplayRepresentation] = [
        .lock: DisplayRepresentation(title: "Lock", image: .init(systemName: "lock.fill")),
        .sleep: DisplayRepresentation(title: "Sleep", image: .init(systemName: "moon.fill"))
    ]
}

enum WidgetPrivacyCopy {
    static let genericLockScreenTitle = "Vetro"
    static let genericLockScreenAccessibilityLabel = "Vetro"
    static let genericControlCenterTitle = "Vetro"
    static let genericControlCenterAccessibilityLabel = "Vetro"

    static func lockScreenText(for _: WidgetHostSnapshot?) -> String {
        genericLockScreenTitle
    }

    static func lockScreenAccessibilityLabel(for _: WidgetHostSnapshot?) -> String {
        genericLockScreenAccessibilityLabel
    }

    static func controlCenterText(for _: WidgetHostSnapshot?) -> String {
        genericControlCenterTitle
    }

    static func controlCenterAccessibilityLabel(for _: WidgetHostSnapshot?) -> String {
        genericControlCenterAccessibilityLabel
    }

    static func controlCenterPowerText(for action: HostPowerControlAction) -> LocalizedStringResource {
        switch action {
        case .lock:
            "Lock Computer"
        case .sleep:
            "Sleep Computer"
        }
    }

    static func controlCenterPowerAccessibilityLabel(for action: HostPowerControlAction) -> LocalizedStringResource {
        controlCenterPowerText(for: action)
    }
}

enum WidgetSnapshotStoreRegistry {
    private static let storeOverride = Mutex<WidgetSnapshotStore?>(nil)

    static func setOverride(_ store: WidgetSnapshotStore?) {
        storeOverride.withLock { $0 = store }
    }

    static func activeStore() -> WidgetSnapshotStore {
        storeOverride.withLock { $0 } ?? WidgetSnapshotStore()
    }
}

enum OSSurfaceLaunchDispatch {
    typealias Handler = @MainActor @Sendable (WidgetLaunchTarget, OSSurfaceLaunchSource) async -> Void

    private struct DispatchState: Sendable {
        var handler: Handler?
        var bufferedLaunch: (target: WidgetLaunchTarget, source: OSSurfaceLaunchSource)?
    }

    private static let state = Mutex(DispatchState())

    static func registerHandler(_ handler: Handler?) -> (target: WidgetLaunchTarget, source: OSSurfaceLaunchSource)? {
        state.withLock { current in
            current.handler = handler
            guard handler != nil else {
                return nil
            }
            let buffered = current.bufferedLaunch
            current.bufferedLaunch = nil
            return buffered
        }
    }

    static func clearBufferedLaunch() {
        state.withLock { $0.bufferedLaunch = nil }
    }

    @MainActor
    static func submit(target: WidgetLaunchTarget, source: OSSurfaceLaunchSource) async {
        let handler = state.withLock { current -> Handler? in
            if let existing = current.handler {
                return existing
            }
            current.bufferedLaunch = (target, source)
            return nil
        }
        if let handler {
            await handler(target, source)
        }
    }
}

enum OSSurfacePowerSource: Equatable, Sendable {
    case appIntent
    case controlCenter
}

struct OSSurfacePowerRequest: Equatable, Sendable {
    let hostID: UUID
    let action: HostPowerControlAction
    let source: OSSurfacePowerSource
}

struct HostPowerUpdate: Equatable, Sendable {
    let hostID: UUID
    let hostName: String
    let powerState: WidgetHostPowerState
}

enum OSSurfacePowerError: Error, Equatable, Sendable {
    case appLocked
    case keychainLocked
    case busyPairing
    case hostNotFound
    case needsPlan
    case hostViewOnly
    case hostNotReady
    case hostFailed
    case hostUnsupported
    case protocolVersionMismatch(UInt16)
    case authFailed
    case anotherMac
    case cloudflareSignInNeeded
    case cloudflareDenied
    case peerDeniedByHost
    case replyUncertain
    case cancelled
    case routeProblem(LocalizedStringResource)
    case unreachable
}

enum OSSurfacePowerExecutionResult: Equatable, Sendable {
    case succeeded(HostPowerUpdate)
    case deferred
    case failed(OSSurfacePowerError)
}

enum OSSurfacePowerDispatch {
    typealias Handler = @MainActor @Sendable (OSSurfacePowerRequest) async -> OSSurfacePowerExecutionResult

    private struct DispatchState: Sendable {
        var handler: Handler?
        var bufferedRequest: OSSurfacePowerRequest?
    }

    private static let state = Mutex(DispatchState())

    static func registerHandler(_ handler: Handler?) -> OSSurfacePowerRequest? {
        state.withLock { current in
            current.handler = handler
            guard handler != nil else {
                return nil
            }
            let buffered = current.bufferedRequest
            current.bufferedRequest = nil
            return buffered
        }
    }

    static func clearBufferedRequest() {
        state.withLock { $0.bufferedRequest = nil }
    }

    static func hasRegisteredHandler() -> Bool {
        state.withLock { $0.handler != nil }
    }

    @MainActor
    static func submit(_ request: OSSurfacePowerRequest) async -> OSSurfacePowerExecutionResult {
        let handler = state.withLock { current -> Handler? in
            if let existing = current.handler {
                return existing
            }
            if request.source == .controlCenter {
                current.bufferedRequest = request
            }
            return nil
        }
        if let handler {
            return await handler(request)
        }
        return request.source == .controlCenter ? .deferred : .failed(.hostNotReady)
    }
}

enum OSSurfaceStatusDispatch {
    typealias Handler = @MainActor @Sendable (UUID) async -> Void

    private static let handler = Mutex<Handler?>(nil)

    static func registerHandler(_ newHandler: Handler?) {
        handler.withLock { $0 = newHandler }
    }

    @MainActor
    static func refresh(hostID: UUID) async {
        for _ in 0 ..< 20 {
            if let handler = handler.withLock(\.self) {
                await handler(hostID)
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}

struct WidgetHostEntity: AppEntity, Equatable, Hashable, Sendable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Computer")
    static let defaultQuery = WidgetHostEntityQuery()

    let id: UUID
    let displayName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)", image: .init(systemName: "desktopcomputer"))
    }

    init(id: UUID, displayName: String) {
        self.id = id
        self.displayName = displayName
    }

    init(snapshot: WidgetHostSnapshot) {
        id = snapshot.id
        displayName = snapshot.displayName
    }
}

struct WidgetHostEntityQuery: EntityStringQuery, Sendable {
    func entities(for identifiers: [UUID]) async throws -> [WidgetHostEntity] {
        let wanted = Set(identifiers)
        let payload = WidgetSnapshotStoreRegistry.activeStore().loadRecovering()
        return payload.hosts
            .filter { wanted.contains($0.id) }
            .map(WidgetHostEntity.init(snapshot:))
    }

    func entities(matching string: String) async throws -> [WidgetHostEntity] {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = WidgetSnapshotStoreRegistry.activeStore().loadRecovering()
        guard !trimmed.isEmpty else {
            return payload.hosts.map(WidgetHostEntity.init(snapshot:))
        }
        return payload.hosts
            .filter { $0.displayName.localizedCaseInsensitiveContains(trimmed) }
            .map(WidgetHostEntity.init(snapshot:))
    }

    func suggestedEntities() async throws -> [WidgetHostEntity] {
        WidgetSnapshotStoreRegistry.activeStore()
            .loadRecovering()
            .hosts
            .map(WidgetHostEntity.init(snapshot:))
    }
}

struct LaunchVetroControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Connect to a Computer"
    static let description = IntentDescription("Opens Vetro with the screen of a computer.")
    static let supportedModes: IntentModes = .foreground
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let isDiscoverable = false

    @Parameter(title: "Computer")
    var host: WidgetHostEntity?

    init() {}

    init(host: WidgetHostEntity?) {
        self.host = host
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let host {
            await OSSurfaceLaunchDispatch.submit(target: .host(host.id), source: .controlCenter)
        }
        return .result()
    }
}

struct RunHostPowerControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Lock or Sleep a Computer"
    static let description = IntentDescription("Opens Vetro, then locks a computer or puts it to sleep.")
    static let supportedModes: IntentModes = .foreground
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let isDiscoverable = false

    @Parameter(title: "Computer")
    var host: WidgetHostEntity?

    @Parameter(title: "Power Action")
    var action: HostPowerControlAction

    init() {
        action = .lock
    }

    init(host: WidgetHostEntity?, action: HostPowerControlAction) {
        self.host = host
        self.action = action
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let host {
            _ = await OSSurfacePowerDispatch.submit(
                OSSurfacePowerRequest(hostID: host.id, action: action, source: .controlCenter)
            )
        }
        return .result()
    }
}

struct RefreshHostStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh"
    static let description = IntentDescription("Reads the free disk space and memory of a computer again.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let isDiscoverable = false
    static var allowedExecutionTargets: IntentExecutionTargets {
        .main
    }

    @Parameter(title: "Computer")
    var hostID: String

    init() {}

    init(hostID: UUID) {
        self.hostID = hostID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let hostID = UUID(uuidString: hostID) {
            await OSSurfaceStatusDispatch.refresh(hostID: hostID)
        }
        return .result()
    }
}
