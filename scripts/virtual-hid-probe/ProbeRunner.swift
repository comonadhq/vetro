import Foundation

@MainActor
protocol ProbeDevice: AnyObject {
    func send(_ report: Data) async throws
    func close() async -> Bool
}

@MainActor
protocol ProbeMac: AnyObject {
    var hasEntitlement: Bool { get }
    var canPostEvents: Bool { get }
    var layout: String { get }
    var conditions: String { get }
    var permittedGamepad: ProbeDeviceKind? { get }
    func prepare(_ part: ProbePart) async -> String?
    func obstacle(for row: ProbeRow) async -> String?
    func open(_ kind: ProbeDeviceKind) async -> (any ProbeDevice)?
    func post(_ key: ProbeKey, isDown: Bool)
    func postMove()
    func stopProcessWithKeyDown(_ path: ProbePath) async -> String
    func takeSight(of row: ProbeRow) -> ProbeSight
    func ask(_ part: ProbePart) async -> String
    func pause(_ duration: Duration) async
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
    case notStarted(cause: String)

    var words: String {
        switch self {
        case let .measured(sight, answer, problem):
            [sight.words, answer, problem].compactMap(\.self).joined(separator: ", ")
        case let .notStarted(cause):
            "not measured, because \(cause)"
        }
    }

    var isMeasured: Bool {
        if case .measured = self { true } else { false }
    }

    var isOneCharacter: Bool {
        if case let .measured(.typed(text), _, nil) = self { text.count == 1 } else { false }
    }
}

struct ProbeResult: Equatable, Sendable {
    let part: ProbePart
    let outcome: ProbeOutcome
    let layout: String
    let conditions: String
}

enum ProbeControl: Equatable, Sendable {
    case open
    case passed(layout: String)
    case failed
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
        else { return "Click Permit, allow this app to control all applications, then start the part again." }
        guard row != .textField else { return nil }
        guard case let .passed(controlLayout) = control else {
            return "Row 1 must first type 1 character through each path."
        }
        if row == .secondLayout, mac.layout == controlLayout {
            return "Choose a second keyboard layout first."
        }
        if row == .permittedGamepad, mac.permittedGamepad == nil {
            return "Start the script with --gamepad-id."
        }
        return nil
    }

    var control: ProbeControl {
        let controls = results.filter { $0.part.row == .textField }
        guard controls.count == ProbePath.allCases.count, let layout = controls.first?.layout else { return .open }
        let isPassed = controls.allSatisfy { $0.outcome.isOneCharacter && $0.layout == layout }
        return isPassed ? .passed(layout: layout) : .failed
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
        if let cause = await mac.prepare(part) { return .notStarted(cause: cause) }
        _ = mac.takeSight(of: part.row)
        let problem = await act(part.row, part.path)
        await mac.pause(.seconds(2))
        let sight = mac.takeSight(of: part.row)
        let answer = part.row.needsAnswer ? await mac.ask(part) : nil
        return .measured(sight, answer: answer, problem: problem)
    }

    private func lastLook(at row: ProbeRow) async -> String? {
        let obstacle = await mac.obstacle(for: row)
        conditionsAtPress = "\(mac.layout), \(mac.conditions)"
        return obstacle
    }

    private func act(_ row: ProbeRow, _ path: ProbePath) async -> String? {
        if row == .stoppedProcess {
            if let obstacle = await lastLook(at: row) { return obstacle }
            return await mac.stopProcessWithKeyDown(path)
        }
        switch path {
        case .event:
            if let obstacle = await lastLook(at: row) { return obstacle }
            mac.post(row.key, isDown: true)
            await mac.pause(.milliseconds(50))
            mac.post(row.key, isDown: false)
            if row == .gameInput { mac.postMove() }
            return nil
        case .virtual:
            return await pressVirtual(row)
        }
    }

    private func pressVirtual(_ row: ProbeRow) async -> String? {
        let buttonA = Data([1, 0, 0, 0, 0, 0])
        switch row {
        case .ownGamepad:
            return await press(buttonA, on: .ownGamepad, in: row)
        case .permittedGamepad:
            guard let gamepad = mac.permittedGamepad else { return "no device ID" }
            return await connect(gamepad, in: row)
        case .gameInput:
            let key = await press(row.key.downReport, on: .keyboard, in: row)
            let move = await press(Data([0, 4, 0]), on: .mouse, in: row)
            return key ?? move
        default:
            return await press(row.key.downReport, on: .keyboard, in: row)
        }
    }

    private func connect(_ kind: ProbeDeviceKind, in row: ProbeRow) async -> String? {
        guard let device = await mac.open(kind) else { return "no device" }
        await mac.pause(.seconds(2))
        _ = await lastLook(at: row)
        return await device.close() ? nil : "the device stayed after close"
    }

    private func press(_ report: Data, on kind: ProbeDeviceKind, in row: ProbeRow) async -> String? {
        guard let device = await mac.open(kind) else { return "no device" }
        await mac.pause(.seconds(2))
        var problems: [String] = []
        if let obstacle = await lastLook(at: row) {
            problems.append(obstacle)
        } else {
            problems += await sendAndRelease(report, to: device, allUp: kind.allUpReport)
        }
        if await !device.close() {
            problems.append("the device stayed after close")
        }
        return problems.isEmpty ? nil : problems.joined(separator: ", ")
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
        await mac.pause(.milliseconds(500))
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
        case .failed: "Row 1 did not type 1 character through each path, so this run is not valid."
        }
        return ([validity] + facts.map { "- \($0)" } + [""] + header + rows + [""] + conditions).joined(separator: "\n")
    }
}
