import AgentHook
import Foundation

@MainActor
final class HostAgentHookSettings {
    private static let fileKey = "uk.co.comonad.vetro.host.agentHookFile"
    private static let entryLeftKey = "uk.co.comonad.vetro.host.agentHookEntryLeft"

    private let defaults: UserDefaults?
    private var savedPath: String?
    private(set) var isEntryLeft: Bool

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        savedPath = defaults?.string(forKey: Self.fileKey)
        isEntryLeft = defaults?.bool(forKey: Self.entryLeftKey) ?? false
    }

    var file: URL? {
        savedPath.map { URL(fileURLWithPath: $0) }
    }

    func save(_ file: URL?, isEntryLeft: Bool = false) {
        savedPath = file?.path(percentEncoded: false)
        self.isEntryLeft = isEntryLeft
        defaults?.set(savedPath, forKey: Self.fileKey)
        defaults?.set(isEntryLeft, forKey: Self.entryLeftKey)
    }
}

@MainActor
struct HostAgentHookServices {
    let files: HostAgentHookFiles
    let settings: HostAgentHookSettings
    let usualFile: URL
    let socketPath: String
    var isInstalled = true

    static func live(defaults: UserDefaults, bundle: Bundle = .main) -> Self {
        Self(
            files: HostAgentHookFiles(helper: bundle.bundlePath + AgentHookSettings.helperPath),
            settings: HostAgentHookSettings(defaults: defaults),
            usualFile: AgentHookPlace.settings(),
            socketPath: AgentHookPlace.socket(host: bundle.bundleIdentifier ?? "uk.co.comonad.vetro.host"),
            isInstalled: HostAppBootstrap.isOnWritableVolume(bundleURL: bundle.bundleURL)
        )
    }

    static func temporary() -> Self {
        let folder = URL(fileURLWithPath: "/tmp/vetro-agent-\(UUID().uuidString.prefix(8))")
        return Self(
            files: HostAgentHookFiles(helper: "/Applications/Vetro for Mac.app" + AgentHookSettings.helperPath),
            settings: HostAgentHookSettings(),
            usualFile: AgentHookPlace.settings(home: folder),
            socketPath: folder.appending(path: "ask.sock").path(percentEncoded: false)
        )
    }
}

struct AgentHookPause: Equatable, Sendable {
    static let mostRefusals = 3
    static let length = Duration.seconds(600)

    private var refusals = 0
    private var end: ContinuousClock.Instant?

    func isActive(at now: ContinuousClock.Instant) -> Bool {
        end.map { now < $0 } ?? false
    }

    mutating func note(isRefusal: Bool, at now: ContinuousClock.Instant) {
        guard isRefusal else {
            self = Self()
            return
        }
        refusals += 1
        if refusals >= Self.mostRefusals {
            refusals = 0
            end = now + Self.length
        }
    }
}

enum AgentHookStatus: Equatable, Sendable {
    case off
    case answers(URL)
    case doesNotAnswer(URL)
    case entryLeft(URL)
}

struct HostAgentHookState {
    let services: HostAgentHookServices
    var change: AgentHookChange?
    var problem: AgentHookProblem?
    var pause = AgentHookPause()
    var server: AgentHookServer?

    @MainActor
    var status: AgentHookStatus {
        guard let file = services.settings.file else {
            return .off
        }
        if services.settings.isEntryLeft {
            return .entryLeft(file)
        }
        return server == nil ? .doesNotAnswer(file) : .answers(file)
    }

    @MainActor
    var needsOtherFolder: Bool {
        status == .off && problem == .settingsNotReadable
    }
}
