import CoreProtocol
import Foundation

struct CleanupActivity: Equatable, Sendable {
    let openApps: Set<String>
    private let programsInHome: [[String]]?
    private let hostBundle: [String]?

    init(system: any CleanupSystemPort, homeDirectoryPath: String, hostBundlePath: String) {
        openApps = system.openAppIdentifiers()
        hostBundle = Self.components(of: hostBundlePath)
        let home = Self.components(of: homeDirectoryPath) ?? []
        programsInHome = system.programPaths()?
            .compactMap(Self.components)
            .filter { CarePathNormalizer.isStrictDescendant($0, of: home) }
    }

    func refusal(for path: String, kind: CleanupGroupKind) -> CareDenialReason? {
        guard let programsInHome, let item = Self.components(of: path) else {
            return .inUse
        }
        if let hostBundle, CarePathNormalizer.isEqualOrDescendant(hostBundle, of: item) {
            return .vetroHostProtected
        }
        let holdsProgram = programsInHome.contains { CarePathNormalizer.isEqualOrDescendant($0, of: item) }
        return holdsProgram || CleanupPolicy.isAppOpen(path: path, kind: kind, openApps: openApps) ? .runningApp : nil
    }

    private static func components(of path: String) -> [String]? {
        CarePathNormalizer.components(of: CarePathNormalizer.withoutSystemLinks(path))
    }
}
