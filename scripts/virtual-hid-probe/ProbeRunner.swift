import Foundation

@MainActor
protocol ProbeDevice: AnyObject {
    func send(_ report: Data) async throws
    func close() async -> Bool
}

@MainActor
protocol ProbeSecondProcess: AnyObject {
    func press() async -> Bool
    func stop() async
}

@MainActor
protocol ProbeMac: AnyObject {
    var hasEntitlement: Bool { get }
    var canPostEvents: Bool { get }
    var layout: String { get }
    var permittedGamepad: ProbeDeviceKind? { get }
    func getReady(for part: ProbePart)
    func begin(_ part: ProbePart)
    func look() -> ProbeSurroundings
    func open(_ kind: ProbeDeviceKind) async -> (any ProbeDevice)?
    func post(_ key: ProbeKey, isDown: Bool)
    func postMove()
    func startSecondProcess(_ path: ProbePath) async -> (any ProbeSecondProcess)?
    func keyAfterTheStop() async -> String
    func playSound()
    func takeSight(of row: ProbeRow) -> ProbeSight
    func ask(_ part: ProbePart) async -> String
    func pause(_ duration: Duration) async
}

struct ProbeSurroundings: Equatable, Sendable {
    static let keyboardAssistant = "com.apple.KeyboardSetupAssistant"

    var isLocked = false
    var isDisplayDark = false
    var ownerOfPasswordField: String?
    var frontApp = "none"
    var isProbeInFront = false
    var hasCursor = false

    var words: String {
        [
            "locked \(isLocked)", "display dark \(isDisplayDark)",
            "password field of \(ownerOfPasswordField ?? "no app")", "in front \(frontApp)"
        ].joined(separator: ", ")
    }

    func missingTarget(of row: ProbeRow) -> String? {
        switch row {
        case .lockScreen:
            return isLocked ? nil : "the Mac was not locked"
        case .systemPrompt, .passwordManager:
            if isLocked { return "the Mac was locked" }
            if ownerOfPasswordField == nil { return "macOS reported no open password field" }
            return frontApp == Self.keyboardAssistant ? "Keyboard Setup Assistant was in front" : nil
        case .darkDisplay:
            if isLocked { return "the Mac locked itself, so the password delay of the Lock Screen is too short" }
            return isDisplayDark ? missingWindow : "the display was on"
        default:
            return missingWindow
        }
    }

    var missingWindow: String? {
        if isLocked { return "the Mac was locked" }
        guard isProbeInFront else { return "the probe window was not in front" }
        return hasCursor ? nil : "the text field of the probe had no cursor"
    }
}

enum ProbeSight: Equatable, Sendable {
    case typed(String)
    case counted(String)
    case nothingToSee

    var words: String? {
        switch self {
        case let .typed(text): text.isEmpty ? "0" : "\(text.count) (\(text))"
        case let .counted(text): text
        case .nothingToSee: nil
        }
    }
}

enum ProbeOutcome: Equatable, Sendable {
    case measured(ProbeSight, answer: String?, problem: String?)
    case notMeasured(cause: String)

    var words: String {
        switch self {
        case let .measured(sight, answer, problem):
            [sight.words, answer, problem].compactMap(\.self).joined(separator: ", ")
        case let .notMeasured(cause):
            "not measured, because \(cause)"
        }
    }

    var isMeasured: Bool {
        if case .measured = self { true } else { false }
    }

    var isOneCharacter: Bool {
        if case let .measured(.typed(text), _, _) = self { text.count == 1 } else { false }
    }

    var problem: String? {
        if case let .measured(_, _, problem) = self { problem } else { nil }
    }
}

struct ProbeResult: Equatable, Sendable {
    let part: ProbePart
    let outcome: ProbeOutcome
    let layout: String
    let conditions: String
}

private struct ProbePress {
    let kind: ProbeDeviceKind
    let reports: [Data]
}

private enum ProbeAct {
    case sent(problem: String?)
    case notSent(cause: String)
}

enum ProbeControl: Equatable, Sendable {
    case open
    case passed(layout: String)
    case failed(cause: String)
}

@MainActor
final class ProbeRunner {
    private let mac: any ProbeMac
    private(set) var results: [ProbeResult] = []
    private var conditionsAtPress = ""

    init(mac: any ProbeMac) {
        self.mac = mac
    }

    func refusal(for row: ProbeRow) -> String? {
        guard mac.hasEntitlement else { return "macOS gave this app no right to a virtual device." }
        guard mac.canPostEvents
        else { return "This app cannot control all applications. Click the first button and follow the steps there." }
        guard row != .textField else { return nil }
        switch control {
        case .open:
            return "Row 1 must first type 1 character in each part."
        case let .failed(cause):
            return "\(cause) Do row 1 again. When it fails again, quit the app. The report then says what is wrong."
        case let .passed(controlLayout) where row == .secondLayout && mac.layout == controlLayout:
            return "Choose a second keyboard layout first."
        case let .passed(controlLayout) where row != .secondLayout && mac.layout != controlLayout:
            return "Choose the keyboard layout of row 1 again."
        case .passed:
            break
        }
        if row == .permittedGamepad, mac.permittedGamepad == nil {
            return "Row 12 needs a device ID. Quit the app, do step 4 again and copy the full line that it prints. "
                + "When that line has no --gamepad-id, leave row 12 out."
        }
        return nil
    }

    var control: ProbeControl {
        let controls = results.filter { $0.part.row == .textField && $0.outcome.isMeasured }
        guard controls.count == ProbePath.allCases.count, let layout = controls.first?.layout else { return .open }
        if let problem = controls.compactMap(\.outcome.problem).first {
            return .failed(cause: "Row 1 had a problem: \(problem).")
        }
        guard controls.allSatisfy(\.outcome.isOneCharacter) else {
            return .failed(cause: "Row 1 did not type 1 character in each part.")
        }
        return controls.allSatisfy { $0.layout == layout }
            ? .passed(layout: layout)
            : .failed(cause: "The 2 parts of row 1 used different keyboard layouts.")
    }

    func run(_ part: ProbePart) async -> String? {
        if let refusal = refusal(for: part.row) { return refusal }
        let layout = mac.layout
        let outcome = await outcome(of: part)
        let isKept = !outcome.isMeasured && results.contains { $0.part == part && $0.outcome.isMeasured }
        if !isKept {
            results.removeAll { $0.part == part }
            results.append(ProbeResult(part: part, outcome: outcome, layout: layout, conditions: conditionsAtPress))
        }
        guard !outcome.isMeasured else { return nil }
        return "Part \(part.number) is \(outcome.words). " + (isKept ? "The earlier result stays." : "Start it again.")
    }

    private func outcome(of part: ProbePart) async -> ProbeOutcome {
        conditionsAtPress = "no key"
        if part.row.needsNewPasswordField, let owner = mac.look().ownerOfPasswordField {
            return .notMeasured(cause: "\(owner) already had a password field open")
        }
        _ = mac.takeSight(of: part.row)
        switch await act(part) {
        case let .notSent(cause):
            return .notMeasured(cause: cause)
        case let .sent(problem):
            await mac.pause(.seconds(2))
            let sight = mac.takeSight(of: part.row)
            mac.playSound()
            let answer = part.row.needsAnswer ? await mac.ask(part) : nil
            return .measured(sight, answer: answer, problem: problem)
        }
    }

    private func waitForTarget(of part: ProbePart) async -> String? {
        if part.row.leavesTheWindow {
            mac.getReady(for: part)
            if let cause = await waitUntilNothingIsMissing(for: part, \.missingWindow) { return cause }
        }
        mac.begin(part)
        if let cause = await waitUntilNothingIsMissing(for: part, { $0.missingTarget(of: part.row) }) { return cause }
        if !part.row.isGamepad { _ = mac.takeSight(of: part.row) }
        return nil
    }

    private func waitUntilNothingIsMissing(
        for part: ProbePart,
        _ missing: (ProbeSurroundings) -> String?
    ) async -> String? {
        let step = Duration.milliseconds(250)
        var waited = Duration.zero
        var steadySince: Duration?
        while true {
            await mac.pause(step)
            waited += step
            let surroundings = mac.look()
            if let cause = missing(surroundings) {
                steadySince = nil
                if waited >= .seconds(60) { return cause }
                continue
            }
            let start = steadySince ?? waited
            steadySince = start
            if waited - start >= part.row.steadyTime {
                conditionsAtPress = "\(mac.layout), \(surroundings.words)"
                return nil
            }
        }
    }

    private func act(_ part: ProbePart) async -> ProbeAct {
        if part.row == .stoppedProcess { return await stopWithKeyDown(part) }
        switch part.path {
        case .event:
            if let cause = await waitForTarget(of: part) { return .notSent(cause: cause) }
            await postEvents(part.row)
            return .sent(problem: nil)
        case .virtual:
            return await pressVirtual(part)
        }
    }

    private func stopWithKeyDown(_ part: ProbePart) async -> ProbeAct {
        guard let second = await mac.startSecondProcess(part.path) else {
            return .notSent(cause: "the second process did not start")
        }
        if let cause = await waitForTarget(of: part) {
            await second.stop()
            return .notSent(cause: cause)
        }
        guard await second.press() else { return .notSent(cause: "the second process had no key down") }
        return await .sent(problem: mac.keyAfterTheStop())
    }

    private func postEvents(_ row: ProbeRow) async {
        mac.post(row.key, isDown: true)
        await mac.pause(.milliseconds(50))
        mac.post(row.key, isDown: false)
        if row == .gameInput { mac.postMove() }
    }

    private func pressVirtual(_ part: ProbePart) async -> ProbeAct {
        let key = ProbePress(kind: .keyboard, reports: [part.row.key.downReport])
        switch part.row {
        case .ownGamepad:
            return await press([ProbePress(kind: .ownGamepad, reports: [Data([1, 0, 0, 0, 0, 0])])], in: part)
        case .permittedGamepad:
            guard let gamepad = mac.permittedGamepad else { return .notSent(cause: "there was no device ID") }
            return await press([ProbePress(kind: gamepad, reports: [])], in: part)
        case .gameInput:
            return await press([key, ProbePress(kind: .mouse, reports: [Data([0, 4, 0])])], in: part)
        default:
            return await press([key], in: part)
        }
    }

    private func press(_ presses: [ProbePress], in part: ProbePart) async -> ProbeAct {
        var devices: [any ProbeDevice] = []
        for press in presses {
            guard let device = await mac.open(press.kind) else { break }
            devices.append(device)
        }
        let hasEachDevice = devices.count == presses.count
        let cause = hasEachDevice ? await waitForTarget(of: part) : "macOS made no virtual device"
        var problems: [String] = []
        if cause == nil {
            for (press, device) in zip(presses, devices) {
                for report in press.reports {
                    problems += await sendAndRelease(report, to: device, allUp: press.kind.allUpReport)
                }
            }
            await mac.pause(.milliseconds(500))
        }
        for device in devices where await !device.close() {
            problems.append("the device stayed after close")
        }
        if let cause {
            return .notSent(cause: ([cause] + problems).joined(separator: ", "))
        }
        return .sent(problem: problems.isEmpty ? nil : problems.joined(separator: ", "))
    }

    private func sendAndRelease(_ report: Data, to device: any ProbeDevice, allUp: Data) async -> [String] {
        var problems: [String] = []
        do {
            try await device.send(report)
        } catch {
            problems.append("macOS refused the report")
        }
        await mac.pause(.milliseconds(50))
        do {
            try await device.send(allUp)
        } catch {
            problems.append("macOS refused the all-zero report")
        }
        return problems
    }
}

enum ProbeReport {
    static func text(results: [ProbeResult], control: ProbeControl, facts: [String]) -> String {
        let header = ["| Row | Target | `CGEventPost` | Virtual HID |", "|---|---|---|---|"]
        let rows = ProbeRow.allCases.map { row in
            let cells = ProbePath.allCases.map { path in
                guard row.paths.contains(path) else { return "not possible" }
                let part = ProbePart(row: row, path: path)
                return results.first { $0.part == part }?.outcome.words ?? "not measured"
            }
            return "| \(row.rawValue) | \(row.target) | \(cells.joined(separator: " | ")) |"
        }
        let conditions = results.map {
            "- Row \($0.part.row.rawValue), \($0.part.path.rawValue): \($0.conditions)."
        }
        let validity = switch control {
        case .open: "Row 1 is not complete, so this run is not valid."
        case .passed: "Row 1 typed 1 character through each path, so this run is valid."
        case let .failed(cause): "\(cause) So this run is not valid."
        }
        return ([validity] + facts.map { "- \($0)" } + [""] + header + rows + [""] + conditions).joined(separator: "\n")
    }
}
