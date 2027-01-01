import Foundation

enum HostSetupProgress: String, Equatable, Sendable {
    case open
    case finished
}

func isHostSetupOpen(saved: HostSetupProgress?, wish: SharingWish) -> Bool {
    switch saved {
    case .open: true
    case .finished: false
    case nil: wish == .notSet
    }
}

enum HostSetupStep: Int, CaseIterable, Identifiable, Sendable {
    case showScreen = 1
    case allowControl
    case scan

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .showScreen: "Show your screen"
        case .allowControl: "Let your phone control it"
        case .scan: "Scan the code"
        }
    }
}

enum HostSetupStepState: Equatable, Sendable {
    case later
    case now
    case done
    case skipped
}

struct HostSetupFacts: Equatable, Sendable {
    var isOpen = true
    var place = HostAppPlace.applications
    var screen = HostScreenAccess.notChecked
    var control = HostControlAccess.notAsked
    var skipped: Set<HostPermission> = []
    var isSharing = false
    var pairedDevices: Int? = 0
    var hasSession = false
    var isViewOnly = false
    var hasPracticed = false
    var hasActedOnWays = false
}

enum HostSetupPage: Hashable, Sendable {
    case move(HostAppMove)
    case showScreen(HostScreenAccess)
    case allowControl(HostControlAccess)
    case readingDevices
    case explainCode
    case scan
    case tryIt
    case homeAndAway

    var step: HostSetupStep? {
        switch self {
        case .showScreen: .showScreen
        case .allowControl: .allowControl
        case .explainCode, .scan: .scan
        case .move, .readingDevices, .tryIt, .homeAndAway: nil
        }
    }
}

func hostSetupPage(for facts: HostSetupFacts) -> HostSetupPage? {
    guard facts.isOpen else {
        return nil
    }
    if case let .elsewhere(move) = facts.place {
        return .move(move)
    }
    if facts.screen.proof == nil, !facts.skipped.contains(.screenRecording) {
        return .showScreen(facts.screen)
    }
    if facts.control != .allowed, !facts.skipped.contains(.accessibility) {
        return .allowControl(facts.control)
    }
    guard let pairedDevices = facts.pairedDevices else {
        return .readingDevices
    }
    if pairedDevices == 0 {
        return facts.isSharing ? .scan : .explainCode
    }
    let canTry = facts.hasSession && facts.screen.proof != nil && facts.control == .allowed && !facts.isViewOnly
    return canTry && !facts.hasPracticed && !facts.hasActedOnWays ? .tryIt : .homeAndAway
}

func hostSetupStepState(_ step: HostSetupStep, for facts: HostSetupFacts) -> HostSetupStepState {
    let isDone = switch step {
    case .showScreen: facts.screen.proof != nil
    case .allowControl: facts.control == .allowed
    case .scan: (facts.pairedDevices ?? 0) > 0
    }
    if isDone {
        return .done
    }
    if hostSetupPage(for: facts)?.step == step {
        return .now
    }
    let isSkipped = switch step {
    case .showScreen: facts.skipped.contains(.screenRecording)
    case .allowControl: facts.skipped.contains(.accessibility)
    case .scan: false
    }
    return isSkipped ? .skipped : .later
}
