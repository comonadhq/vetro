import AskEngine
import Foundation

public enum BoundedPlannerRejection: Equatable, Sendable {
    case backendUnavailable
    case unlistedOption
    case orderDisagreement
    case emptyPlan
    case guardedAction
    case missingRequiredApp
}

public enum BoundedPlannerOutcome: Equatable, Sendable {
    case accepted(String)
    case rejected(BoundedPlannerRejection)
}

public enum BoundedPlannerSelection {
    public static func validate(
        backendReady: Bool,
        firstPass: String?,
        reversedPass: String?,
        allowedOptions: [String],
        requiredApps: Set<String> = [],
        stepsForOption: (String) -> [String] = { [$0] },
        apps: AppNames = .none
    ) -> BoundedPlannerOutcome {
        guard backendReady else { return .rejected(.backendUnavailable) }
        guard let choice = firstPass, allowedOptions.contains(choice) else {
            return .rejected(.unlistedOption)
        }
        guard reversedPass == choice else {
            return .rejected(.orderDisagreement)
        }
        let steps = stepsForOption(choice)
        guard !steps.isEmpty else { return .rejected(.emptyPlan) }
        var coveredApps: Set<String> = []
        for step in steps {
            if AskFinder.staysWithPerson(step) { return .rejected(.guardedAction) }
            if let call = CapabilityCall(step, apps: apps), case let .openApp(name) = call {
                coveredApps.insert(name.lowercased())
            }
        }
        if !requiredApps.isEmpty {
            let needed = Set(requiredApps.map { $0.lowercased() })
            guard needed.isSubset(of: coveredApps) else { return .rejected(.missingRequiredApp) }
        }
        return .accepted(choice)
    }
}
