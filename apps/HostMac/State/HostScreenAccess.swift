import Foundation

enum HostScreenAccess: Equatable, Sendable, CaseIterable {
    case notAsked
    case asked
    case allowedAfterRestart
    case allowed
}

struct HostScreenAccessReading: Equatable, Sendable {
    var isGranted = false
    var isGrantedToANewStart = false
    var hasAsked = false
}

func hostScreenAccess(for reading: HostScreenAccessReading) -> HostScreenAccess {
    if reading.isGranted {
        return .allowed
    }
    if reading.isGrantedToANewStart {
        return .allowedAfterRestart
    }
    return reading.hasAsked ? .asked : .notAsked
}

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
