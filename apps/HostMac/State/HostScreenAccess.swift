import Foundation

struct ScreenProof: Codable, Equatable, Hashable, Sendable {
    let takenAt: Date
    let place: ScreenPlace
}

struct ScreenPlace: Codable, Equatable, Hashable, Sendable {
    let macOSBuild: String
    let vetroVersion: String
}

enum SavedScreenAnswer: Codable, Equatable, Sendable {
    case worked(ScreenProof)
    case refused
}

enum HostScreenSwitch: Hashable, Sendable, CaseIterable {
    case notAsked
    case asked
    case allowedAfterRestart

    func afterNewStart(isOn: Bool) -> Self {
        switch self {
        case .notAsked: isOn ? .allowedAfterRestart : .notAsked
        case .asked, .allowedAfterRestart: isOn ? .allowedAfterRestart : .asked
        }
    }
}

enum HostScreenAccess: Hashable, Sendable {
    case notChecked
    case switchOff(HostScreenSwitch)
    case switchOn
    case asking(wasRefused: Bool)
    case refused
    case works(ScreenProof)

    var proof: ScreenProof? {
        guard case let .works(proof) = self else {
            return nil
        }
        return proof
    }

    var isAsking: Bool {
        guard case .asking = self else {
            return false
        }
        return true
    }

    var wasRefused: Bool {
        switch self {
        case .refused: true
        case let .asking(wasRefused): wasRefused
        case .notChecked, .switchOff, .switchOn, .works: false
        }
    }

    var needsANewStart: Bool {
        switch self {
        case .switchOff(.asked), .switchOff(.allowedAfterRestart): true
        case .switchOff(.notAsked), .notChecked, .switchOn, .asking, .refused, .works: false
        }
    }

    var permission: HostPermissionStatus {
        switch self {
        case .notChecked: .unchecked
        case .switchOn, .works: .allowed
        case .switchOff, .asking, .refused: .notAllowed
        }
    }
}

enum HostScreenEvent: Equatable, Sendable {
    case switchRead(isOn: Bool, hasAsked: Bool)
    case asked
    case newStartRead(isOn: Bool)
    case captureWaits
    case captureRefused
    case captureWorked(ScreenProof)
    case captureEnded
}

func hostScreenAccess(_ access: HostScreenAccess, after event: HostScreenEvent) -> HostScreenAccess {
    switch (event, access) {
    case let (.captureWorked(proof), _):
        .works(proof)
    case (.switchRead(isOn: false, _), .switchOff):
        access
    case let (.switchRead(isOn: false, hasAsked), _):
        .switchOff(hasAsked ? .asked : .notAsked)
    case (.switchRead(isOn: true, _), .notChecked), (.switchRead(isOn: true, _), .switchOff):
        .switchOn
    case (.switchRead(isOn: true, _), _):
        access
    case (.asked, .notChecked), (.asked, .switchOff(.notAsked)):
        .switchOff(.asked)
    case let (.newStartRead(isOn), .switchOff(state)):
        .switchOff(state.afterNewStart(isOn: isOn))
    case (.asked, _), (.newStartRead, _), (.captureWaits, .switchOff), (.captureRefused, .switchOff):
        access
    case (.captureWaits, _):
        .asking(wasRefused: access.wasRefused)
    case (.captureRefused, _):
        .refused
    case let (.captureEnded, .asking(wasRefused)):
        wasRefused ? .refused : .switchOn
    case (.captureEnded, _):
        access
    }
}

func hostScreenAccess(
    _ access: HostScreenAccess,
    remembering answer: SavedScreenAnswer?,
    at place: ScreenPlace
) -> HostScreenAccess {
    guard access == .switchOn else {
        return access
    }
    return switch answer {
    case let .worked(proof) where proof.place == place: .works(proof)
    case .refused: .refused
    case .worked, nil: access
    }
}
