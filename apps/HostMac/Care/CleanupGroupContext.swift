import CoreProtocol
import Foundation

struct CleanupItemIdentity: Equatable, Sendable {
    var label: String?
    var simulatorID: UUID?
    var lastUse: Date?
}

enum CleanupFit: Equatable, Sendable {
    case belongs(CleanupItemIdentity)
    case skipped(CareDenialReason)
    case doesNotBelong
}

struct CleanupGroupContext: Sendable {
    let activity: CleanupActivity
    private let kind: CleanupGroupKind
    private let system: any CleanupSystemPort
    private let installedApps: Set<String>
    private let simulators: [UUID: CleanupSimulator]

    init(kind: CleanupGroupKind, activity: CleanupActivity, system: any CleanupSystemPort) {
        self.kind = kind
        self.system = system
        self.activity = activity
        installedApps = kind == .appLeftovers ? system.installedAppIdentifiers() : []
        let list = kind == .simulators ? system.simulators() ?? [] : []
        simulators = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func fit(
        of attributes: CareFileAttributes,
        at relativeParts: [String],
        limits: CleanupScanLimits,
        today: Date
    ) -> CleanupFit {
        let name = relativeParts.last ?? ""
        let isOldInstaller = CleanupPolicy.placeRefusal(for: relativeParts, kind: .oldInstallers) == nil
            && attributes.changedAt <= today.addingTimeInterval(-limits.installerAge)
        switch kind {
        case .cachesAndLogs, .packageCaches, .deviceSupport, .trash, .otherCaches:
            return .belongs(CleanupItemIdentity())
        case .largeFiles:
            return isOldInstaller ? .doesNotBelong : .belongs(CleanupItemIdentity())
        case .buildData:
            return .belongs(CleanupItemIdentity(label: Self.projectName(from: name)))
        case .simulators:
            guard let id = UUID(uuidString: name), let simulator = simulators[id] else {
                return .doesNotBelong
            }
            return simulator.isShutDown
                ? .belongs(CleanupItemIdentity(label: simulator.name, simulatorID: id, lastUse: simulator.lastUse))
                : .skipped(.inUse)
        case .oldInstallers:
            return isOldInstaller ? .belongs(CleanupItemIdentity()) : .doesNotBelong
        case .appLeftovers:
            let isOld = attributes.changedAt <= today.addingTimeInterval(-limits.leftoverAge)
            return isOld && isOrphan(name)
                ? .belongs(CleanupItemIdentity())
                : .doesNotBelong
        }
    }

    static func projectName(from folderName: String) -> String? {
        let parts = folderName.split(separator: "-")
        guard parts.count > 1, let hash = parts.last, hash.count == 28, hash.allSatisfy(\.isLetter) else {
            return nil
        }
        return parts.dropLast().joined(separator: "-")
    }

    private func isOrphan(_ name: String) -> Bool {
        guard !installedApps.isEmpty, let identifier = CleanupPolicy.leftoverIdentifier(from: name) else {
            return false
        }
        let parts = identifier.split(separator: ".").map(String.init)
        let maker = parts.prefix(2).joined(separator: ".")
        let present = installedApps.union(activity.openApps.compactMap(\.identifier))
        let isMakerPresent = present.contains { $0 == maker || $0.hasPrefix(maker + ".") }
        let prefixes = (2 ... parts.count).map { parts.prefix($0).joined(separator: ".") }
        return !isMakerPresent && !prefixes.contains(where: system.hasApp(withIdentifier:))
    }
}

struct CleanupByteBudget {
    private var left = CareWireLimits.maxPayloadBytes - 256

    mutating func takes(item: CleanupItem) -> Bool {
        spend(2 + item.path.utf8.count + 1 + (item.label.map { 2 + $0.utf8.count } ?? 0) + 25)
    }

    mutating func takes(skipped: CareSkippedEntry) -> Bool {
        spend(3 + skipped.path.utf8.count)
    }

    private mutating func spend(_ bytes: Int) -> Bool {
        guard bytes <= left else {
            return false
        }
        left -= bytes
        return true
    }
}

extension CleanupScanLimits {
    func quietSeconds(for kind: CleanupGroupKind) -> TimeInterval? {
        switch kind {
        case .cachesAndLogs, .buildData, .packageCaches, .deviceSupport, .otherCaches: quietSeconds
        case .appLeftovers: leftoverAge
        case .simulators, .trash, .oldInstallers, .largeFiles: nil
        }
    }
}
