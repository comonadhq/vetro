import Foundation

enum HostControlAccess: Equatable, Sendable, CaseIterable {
    case notAsked
    case asked
    case someApps
    case allowed
}

func hostControlAccess(for permission: HostPermissionStatus, hasAsked: Bool) -> HostControlAccess {
    switch permission {
    case .allowed: .allowed
    case .someApps: .someApps
    case .unchecked, .notAllowed: hasAsked ? .asked : .notAsked
    }
}
