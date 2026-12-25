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
    func prepare(_ row: ProbeRow, _ path: ProbePath) async -> String?
    func obstacle(for row: ProbeRow) async -> String?
    func open(_ kind: ProbeDeviceKind) async -> (any ProbeDevice)?
    func post(_ key: ProbeKey, isDown: Bool)
    func postMove()
    func stopProcessWithKeyDown(_ path: ProbePath) async -> String
    func takeSight(of row: ProbeRow) -> ProbeSight
    func ask(_ row: ProbeRow, _ path: ProbePath) async -> String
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

struct ProbeResult: Equatable, Sendable {
    let row: ProbeRow
    let path: ProbePath
    let outcome: String
    let conditions: String
}

enum ProbeControl: Equatable, Sendable {
    case open
    case passed(layout: String)
    case failed
}

@MainActor
final class ProbeRunner {
    private struct Observation {
        let path: ProbePath
        let sight: ProbeSight
        let problem: String?
        let conditions: String
        var answer: String?
    }

    private let mac: any ProbeMac
    private(set) var results: [ProbeResult] = []
    private(set) var control = ProbeControl.open
    private var conditionsAtPress = ""

    init(mac: any ProbeMac) {
        self.mac = mac
    }

    func refusal(for row: ProbeRow) -> String? {
        guard mac.hasEntitlement else { return "macOS gave this app no right to a virtual device." }
        guard mac.canPostEvents
        else { return "Click Permit, allow this app to control all applications, then click Run again." }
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

    func run(_ row: ProbeRow) async -> String? {
        if let refusal = refusal(for: row) { return refusal }
        let layout = mac.layout
        var observations: [Observation] = []
        for path in row.paths {
            if let problem = await mac.prepare(row, path) { return problem }
            var observation = await observe(row, path)
            if row.needsAnswer { observation.answer = await mac.ask(row, path) }
            observations.append(observation)
        }
        results.removeAll { $0.row == row }
        results += observations.map { result(of: $0, row) }
        if row == .textField {
            let isPassed = observations.allSatisfy { $0.problem == nil && $0.sight.isOneCharacter }
            control = isPassed ? .passed(layout: layout) : .failed
        }
        return nil
    }

    private func observe(_ row: ProbeRow, _ path: ProbePath) async -> Observation {
        _ = mac.takeSight(of: row)
        let problem = await act(row, path)
        await mac.pause(.seconds(2))
        let sight = mac.takeSight(of: row)
        return Observation(path: path, sight: sight, problem: problem, conditions: conditionsAtPress)
    }

    private func lastLook(at row: ProbeRow) async -> String? {
        let obstacle = await mac.obstacle(for: row)
        conditionsAtPress = "\(mac.layout), \(mac.conditions)"
        return obstacle
    }

    private func result(of observation: Observation, _ row: ProbeRow) -> ProbeResult {
        let words = [observation.sight.words, observation.answer, observation.problem].compactMap(\.self)
        return ProbeResult(
            row: row,
            path: observation.path,
            outcome: words.joined(separator: ", "),
            conditions: observation.conditions
        )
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

extension ProbeSight {
    var isOneCharacter: Bool {
        if case let .typed(text) = self { text.count == 1 } else { false }
    }
}

enum ProbeReport {
    static func text(results: [ProbeResult], control: ProbeControl, facts: [String]) -> String {
        let header = ["| Row | Target | `CGEventPost` | Virtual HID |", "|---|---|---|---|"]
        let rows = ProbeRow.allCases.map { row in
            let cells = ProbePath.allCases.map { path in
                guard row.paths.contains(path) else { return "not possible" }
                return results.first { $0.row == row && $0.path == path }?.outcome ?? "not measured"
            }
            return "| \(row.rawValue) | \(row.target) | \(cells.joined(separator: " | ")) |"
        }
        let conditions = results.map { "- Row \($0.row.rawValue), \($0.path.rawValue): \($0.conditions)." }
        let validity = switch control {
        case .open: "Row 1 did not run, so this run is not valid."
        case .passed: "Row 1 typed 1 character through each path, so this run is valid."
        case .failed: "Row 1 did not type 1 character through each path, so this run is not valid."
        }
        return ([validity] + facts.map { "- \($0)" } + [""] + header + rows + [""] + conditions).joined(separator: "\n")
    }
}
