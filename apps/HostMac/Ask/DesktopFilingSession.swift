import CoreProtocol
import Foundation
import Observation
import Synchronization

@MainActor
@Observable
final class DesktopFilingSession {
    enum Stage: Equatable {
        case source
        case finding(URL)
        case preview(FilingPlan)
        case working(FilingReceipt, undo: Bool)
        case moved(FilingReceipt, FilingProblem?)
        case restored
        case failed(FilingProblem)
    }

    let request: FilingRequest
    private(set) var stage = Stage.source
    private(set) var omitted: Set<String> = []
    private var stopRequested = false
    private let bundle: String
    private let allowed: @Sendable () -> Bool
    private let current: @MainActor (HostSessionController) -> Bool

    init(
        _ request: FilingRequest,
        bundle: String,
        allowed: @escaping @Sendable () -> Bool,
        current: @escaping @MainActor (HostSessionController) -> Bool
    ) {
        self.request = request
        self.bundle = bundle
        self.allowed = allowed
        self.current = current
    }

    var isFinished: Bool {
        switch stage {
        case .moved, .restored: true
        default: false
        }
    }

    func stopAfterCurrentFile() -> Bool {
        guard case .working = stage else { return false }
        stopRequested = true
        return true
    }

    var selection: FilingPlan? {
        guard case let .preview(plan) = stage else { return nil }
        return plan.excluding(omitted)
    }

    func include(_ item: FilingPlan.Item, _ selected: Bool) {
        guard case let .preview(plan) = stage, plan.items.contains(item) else { return }
        if selected {
            omitted.remove(item.name)
        } else {
            omitted.insert(item.name)
        }
    }

    func inspect(_ source: URL, on mac: HostSessionController) async {
        switch stage {
        case .source, .failed, .preview: break
        default: return
        }
        guard current(mac) else { return }
        stage = .finding(source)
        omitted.removeAll()
        do {
            let plan = try await FilingPlan.inspect(request, in: source)
            guard current(mac) else { return }
            show(plan, on: mac)
        } catch {
            if current(mac) { stage = .failed(error as? FilingProblem ?? .access) }
        }
    }

    func inspectSelected(_ urls: [URL], on mac: HostSessionController) async {
        guard current(mac), let firstParent = urls.first?.deletingLastPathComponent() else { return }
        stage = .finding(firstParent)
        omitted.removeAll()
        do {
            let plan = try await FilingPlan.inspectSelected(request, urls: urls)
            guard current(mac) else { return }
            show(plan, on: mac)
        } catch {
            if current(mac) { stage = .failed(error as? FilingProblem ?? .changed) }
        }
    }

    private func show(_ plan: FilingPlan, on mac: HostSessionController) {
        stage = .preview(plan)
        mac.ask.services.desktop.talk.changedAt = .now
    }

    func approve(on mac: HostSessionController) async {
        guard let selection, current(mac) else { return }
        await run(FilingReceipt(plan: selection), undo: false, on: mac)
    }

    func undo(on mac: HostSessionController) async {
        guard case let .moved(receipt, _) = stage, receipt.canUndo, current(mac) else { return }
        mac.ask.services.desktop.remaining = []
        await run(receipt, undo: true, on: mac)
    }

    private func run(_ initial: FilingReceipt, undo: Bool, on mac: HostSessionController) async {
        stopRequested = false
        var receipt = initial
        repeat {
            guard current(mac) else { return }
            if stopRequested {
                stage = receipt.canUndo ? .moved(receipt, .interrupted) : .failed(.interrupted)
                return
            }
            stage = .working(receipt, undo: undo)
            let step = FilingStep(receipt, verify: undo && receipt == initial)
            let outcome = await mac.inputEngine.performLocalAction(
                in: bundle, while: allowed, unless: { nil }, { step.perform(undo: undo) }
            )
            guard current(mac) else { return }
            let result = step.result
            receipt = result.receipt
            guard outcome == .done else {
                if case .blocked = outcome {
                    mac.ask.services.desktop.cancel(outcome)
                    return
                }
                let problem = result.problem ?? .interrupted
                stage = receipt.canUndo ? .moved(receipt, problem) : .failed(problem)
                return
            }
            await Task.yield()
        } while undo ? receipt.canUndo : !receipt.complete
        guard current(mac) else { return }
        mac.ask.services.preferences.activity.record(undo ? .restore : .files, .confirmed)
        stage = undo ? .restored : .moved(receipt, nil)
    }
}

private final class FilingStep: Sendable {
    struct Result: Sendable {
        var receipt: FilingReceipt
        var problem: FilingProblem?
    }

    private let state: Mutex<Result>
    private let verify: Bool
    var result: Result { state.withLock { $0 } }

    init(_ receipt: FilingReceipt, verify: Bool) {
        state = Mutex(Result(receipt: receipt))
        self.verify = verify
    }

    func perform(undo: Bool) -> AskEnd {
        state.withLock { result in
            do {
                if verify { try result.receipt.verifyUndo() }
                try result.receipt.advance(undo: undo)
                return .done
            } catch {
                result.problem = error as? FilingProblem ?? .changed
                return .failed
            }
        }
    }
}
