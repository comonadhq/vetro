import Foundation

struct FitPlan: Equatable, Sendable {
    enum Start: Equatable, Sendable {
        case person
        case savedChoice
    }

    let start: Start
    var earlierSetup: ScreenSetup?
    var earlierDisplayID: UInt32?
    var roomierSizes: [MacTextSize] = []
}

enum FitEvent: Equatable, Sendable {
    case start(FitPlan)
    case listed([WindowKey])
    case listFailed(ClientWindowsState.Problem)
    case displayShown
    case displayMissing
    case arranged
    case refused(ClientWindowsState.Problem)
    case undo
    case messageEnded
    case otherPicture
    case locked
}

enum FitEffect: Equatable, Sendable {
    case askForWindows
    case showWholePicture
    case askForDisplay(MacTextSize?)
    case arrange(WindowKey)
    case saveView
    case restoreView(FitPlan)
    case endDisplay(keepsChoice: Bool)
    case showEarlierDisplay(FitPlan)
    case tell(ClientWindowsState.Problem)
}

enum FitState: Equatable, Sendable {
    typealias Step = (state: FitState, effects: [FitEffect])

    case idle
    case findingWindow(FitPlan)
    case makingDisplay(FitPlan, window: WindowKey)
    case bringingWindow(FitPlan, window: WindowKey)
    case fitted(FitPlan)
    case goingBack(FitPlan, because: ClientWindowsState.Problem?)

    var isWorking: Bool {
        switch self {
        case .idle, .fitted: false
        case .findingWindow, .makingDisplay, .bringingWindow, .goingBack: true
        }
    }

    var plan: FitPlan? {
        switch self {
        case .idle: nil
        case let .findingWindow(plan), let .makingDisplay(plan, _), let .bringingWindow(plan, _), let .fitted(plan),
             let .goingBack(plan, _): plan
        }
    }

    var planWithTemporaryView: FitPlan? {
        switch self {
        case let .makingDisplay(plan, _), let .bringingWindow(plan, _): plan
        case .idle, .findingWindow, .fitted, .goingBack: nil
        }
    }

    func step(_ event: FitEvent) -> Step {
        switch self {
        case .idle: begin(event)
        case let .findingWindow(plan): findWindow(event, plan)
        case let .makingDisplay(plan, window): makeDisplay(event, plan, window)
        case let .bringingWindow(plan, window): bringWindow(event, plan, window)
        case let .fitted(plan): rest(event, plan)
        case let .goingBack(plan, problem): goBack(event, plan, problem)
        }
    }

    private func begin(_ event: FitEvent) -> Step {
        switch event {
        case let .start(plan): (.findingWindow(plan), [.askForWindows])
        case .listed, .listFailed, .displayShown, .displayMissing, .arranged, .refused, .undo, .messageEnded,
             .otherPicture, .locked: (self, [])
        }
    }

    private func findWindow(_ event: FitEvent, _ plan: FitPlan) -> Step {
        switch event {
        case let .listed(windows):
            guard let front = windows.first else {
                return (.idle, plan.told(.noWindow))
            }
            let view: [FitEffect] = plan.earlierSetup == nil ? [] : [.showWholePicture]
            return (.makingDisplay(plan, window: front), view + [.askForDisplay(nil)])
        case let .listFailed(problem):
            return (.idle, plan.told(problem))
        case .otherPicture, .locked:
            return (.idle, [])
        case .start, .displayShown, .displayMissing, .arranged, .refused, .undo, .messageEnded:
            return (self, [])
        }
    }

    private func makeDisplay(_ event: FitEvent, _ plan: FitPlan, _ window: WindowKey) -> Step {
        switch event {
        case .displayShown: (.bringingWindow(plan, window: window), [.askForWindows])
        case .displayMissing, .otherPicture: (.idle, [.restoreView(plan)])
        case .locked: plan.undone(because: nil)
        case .start, .listed, .listFailed, .arranged, .refused, .undo, .messageEnded: (self, [])
        }
    }

    private func bringWindow(_ event: FitEvent, _ plan: FitPlan, _ window: WindowKey) -> Step {
        switch event {
        case let .listed(windows):
            guard let front = windows.first else {
                return plan.undone(because: .noWindow)
            }
            let target = windows.contains(window) ? window : front
            return (.bringingWindow(plan, window: target), [.arrange(target)])
        case .displayShown:
            return (self, [.askForWindows])
        case .arranged:
            return plan.start == .person ? (.fitted(plan), [.saveView]) : (.idle, [])
        case .refused(.refused(.tooLarge, app: _)) where !plan.roomierSizes.isEmpty:
            return (.makingDisplay(plan.withoutTheNextSize, window: window), [.askForDisplay(plan.roomierSizes.first)])
        case let .refused(problem), let .listFailed(problem):
            return plan.undone(because: problem)
        case .locked:
            return plan.undone(because: nil)
        case .displayMissing:
            return (.idle, [.restoreView(plan)])
        case .otherPicture:
            return (.idle, [])
        case .start, .undo, .messageEnded:
            return (self, [])
        }
    }

    private func rest(_ event: FitEvent, _ plan: FitPlan) -> Step {
        switch event {
        case .undo: plan.undone(because: nil)
        case .messageEnded, .otherPicture, .displayMissing, .locked: (.idle, [])
        case .start, .listed, .listFailed, .displayShown, .arranged, .refused: (self, [])
        }
    }

    private func goBack(_ event: FitEvent, _ plan: FitPlan, _ problem: ClientWindowsState.Problem?) -> Step {
        let reason = problem.map { [FitEffect.tell($0)] } ?? []
        return switch event {
        case .displayMissing: (.idle, [.showEarlierDisplay(plan)] + reason)
        case .displayShown: (.idle, reason)
        case .otherPicture: (.idle, [])
        case .start, .listed, .listFailed, .arranged, .refused, .undo, .messageEnded, .locked: (self, [])
        }
    }
}

private extension FitPlan {
    var withoutTheNextSize: Self {
        var next = self
        next.roomierSizes.removeFirst()
        return next
    }

    func told(_ problem: ClientWindowsState.Problem) -> [FitEffect] {
        start == .person ? [.tell(problem)] : []
    }

    func undone(because problem: ClientWindowsState.Problem?) -> FitState.Step {
        (.goingBack(self, because: problem), [.restoreView(self), .endDisplay(keepsChoice: start == .savedChoice)])
    }
}
