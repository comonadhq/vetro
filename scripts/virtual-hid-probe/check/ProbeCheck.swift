import Foundation

struct ReportRefused: Error {}

@MainActor
final class SimulatedDevice: ProbeDevice {
    private let mac: SimulatedMac
    private let kind: ProbeDeviceKind

    init(mac: SimulatedMac, kind: ProbeDeviceKind) {
        self.mac = mac
        self.kind = kind
    }

    func send(_ report: Data) async throws {
        mac.log.append("send \(report.map { String($0) }.joined(separator: "."))")
        if mac.refusesDownReports, report != kind.allUpReport { throw ReportRefused() }
        if report != kind.allUpReport { mac.type(.virtual) }
    }

    func close() async -> Bool {
        mac.log.append("close")
        mac.openDevices -= 1
        return mac.removesDevices
    }
}

@MainActor
final class SimulatedMac: ProbeMac {
    var hasEntitlement = true
    var canPostEvents = true
    var layout = "ABC"
    var conditions: String {
        "after \(log.last ?? "nothing")"
    }

    var obstacle: String?
    var permittedGamepad: ProbeDeviceKind?
    var unreachable: Set<ProbePath> = []
    var makesDevices = true
    var refusesDownReports = false
    var removesDevices = true
    var typesThrough: Set<ProbePath> = [.event, .virtual]
    var openDevices = 0
    var log: [String] = []
    private var typed = ""

    func type(_ path: ProbePath) {
        if typesThrough.contains(path) { typed += "a" }
    }

    func prepare(_ part: ProbePart) async -> String? {
        if part.row.needsAnswer { log.append("prepare \(part.path.rawValue)") }
        return unreachable.contains(part.path) ? "the Mac did not lock in 60 seconds" : nil
    }

    func obstacle(for _: ProbeRow) async -> String? {
        obstacle
    }

    func open(_ kind: ProbeDeviceKind) async -> (any ProbeDevice)? {
        log.append("open \(kind.vendorID)")
        guard makesDevices else { return nil }
        openDevices += 1
        return SimulatedDevice(mac: self, kind: kind)
    }

    func post(_ key: ProbeKey, isDown: Bool) {
        log.append("event \(key) \(isDown ? "down" : "up")")
        if isDown { type(.event) }
    }

    func postMove() {
        log.append("event move")
    }

    func stopProcessWithKeyDown(_ path: ProbePath) async -> String {
        log.append("stop \(path.rawValue)")
        return "the key stayed down"
    }

    func takeSight(of row: ProbeRow) -> ProbeSight {
        defer { typed = "" }
        return row == .lockScreen ? .nothingToSee : .typed(typed)
    }

    func ask(_ part: ProbePart) async -> String {
        log.append("ask \(part.path.rawValue)")
        return "1 dot"
    }

    func pause(_: Duration) async {}
}

struct ParsedDescriptor {
    var inputBits = 0
    var gamepadMask: UInt32 = 0
    var isClosed = false

    init(_ descriptor: Data) {
        var page: UInt32 = 0
        var size = 0
        var count = 0
        var depth = 0
        var usages: [UInt32] = []
        var minimum: UInt32 = 0
        var bytes = Array(descriptor)[...]
        while let head = bytes.popFirst() {
            let length = [0, 1, 2, 4][Int(head & 3)]
            let value = bytes.prefix(length).enumerated()
                .reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * $1.offset) }
            bytes = bytes.dropFirst(length)
            switch head & 0xFC {
            case 0x04: page = value
            case 0x74: size = Int(value)
            case 0x94: count = Int(value)
            case 0x08: usages.append(value)
            case 0x18: minimum = value
            case 0x28: usages += Array(minimum ... value)
            case 0x80:
                inputBits += size * count
                if value & 0x27 == 0x02 { usages.forEach { gamepadMask |= Self.bit(page, $0) } }
                usages = []
            case 0x90: usages = []
            case 0xA0: depth += 1
                usages = []
            case 0xC0: depth -= 1
            default: break
            }
        }
        isClosed = depth == 0
    }

    private static func bit(_ page: UInt32, _ usage: UInt32) -> UInt32 {
        switch (page, usage) {
        case (0x09, 1 ... 14): 1 << (usage - 1)
        case (0x01, 0x90 ... 0x93): 1 << (usage - 0x90 + 8)
        case (0x01, 0x30 ... 0x32), (0x01, 0x35): 1 << (usage - 0x30 + 12)
        default: 0
        }
    }
}

extension ProbeRunner {
    var words: [String] {
        results.map(\.outcome.words)
    }

    func runEach(_ row: ProbeRow) async -> [String] {
        var notes: [String?] = []
        for part in row.parts {
            await notes.append(run(part))
        }
        return notes.compactMap(\.self)
    }
}

@main
@MainActor
struct ProbeCheck {
    static var failures: [String] = []

    static func expect<Value: Equatable>(_ value: Value, _ expected: Value, _ words: String) {
        if value != expected { failures.append("\(words): \(value) is not \(expected)") }
    }

    static func main() async {
        checkArguments()
        checkDescriptors()
        await checkRefusals()
        await checkControlRow()
        await checkEachRow()
        await checkProblems()
        await checkObstacle()
        await checkOrderWithAnswers()
        await checkSavedParts()
        checkWords()
        checkReport()
        checkReference()
        failures.forEach { print("failed:", $0) }
        print(failures.isEmpty ? "The rules of the probe hold." : "\(failures.count) checks failed.")
        exit(failures.isEmpty ? 0 : 1)
    }

    static func checkArguments() {
        let arguments = ProbeArguments(["probe", "--report", "/tmp/a report", "--gamepad-id", "4d:5"])
        expect(arguments.report, URL(filePath: "/tmp/a report"), "The report goes to the given file")
        expect(arguments.gamepad, .gamepad(vendorID: 0x4D, productID: 5), "The device ID is hexadecimal")
        expect(ProbeArguments(["probe", "--gamepad-id", "4d"]).gamepad, nil, "Half an ID is no ID")
    }

    static func checkDescriptors() {
        for kind in [ProbeDeviceKind.keyboard, .mouse, .ownGamepad] {
            let parsed = ParsedDescriptor(kind.descriptor)
            expect(parsed.inputBits, kind.allUpReport.count * 8, "\(kind.product) has reports of the declared size")
            expect(parsed.isClosed, true, "\(kind.product) closes each collection")
            expect(kind.vendorID, 1, "\(kind.product) uses vendor ID 1")
        }
        let extendedMask: UInt32 = 0x27FFF
        expect(ParsedDescriptor(ProbeDescriptor.extendedGamepad).gamepadMask, extendedMask, "The gamepad is extended")
        expect(ProbeKey.letterA.downReport, Data([0, 0, 4, 0, 0, 0, 0, 0]), "The letter is A")
        expect(ProbeKey.globe.downReport, Data([0, 0, 0, 0, 0, 0, 0, 1]), "The Globe key is the last byte")
    }

    static func checkRefusals() async {
        for change in [{ $0.hasEntitlement = false }, { $0.canPostEvents = false }] as [(SimulatedMac) -> Void] {
            let mac = SimulatedMac()
            change(mac)
            let runner = ProbeRunner(mac: mac)
            for part in ProbeRow.allCases.flatMap(\.parts) {
                let refusal = await runner.run(part)
                expect(refusal == nil, false, "Row \(part.row.rawValue) needs both rights")
            }
            expect(mac.log, [], "A refused run does nothing")
        }
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        for part in ProbeRow.allCases.dropFirst().flatMap(\.parts) {
            let refusal = await runner.run(part)
            expect(
                refusal,
                "Row 1 must first type 1 character through each path.",
                "Row \(part.row.rawValue) waits for row 1"
            )
        }
        expect(mac.log, [], "No row starts before row 1")
    }

    static func checkControlRow() async {
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        await expect(runner.runEach(.textField), [], "Row 1 runs")
        let wanted = [
            "event letterA down",
            "event letterA up",
            "open 1",
            "send 0.0.4.0.0.0.0.0",
            "send 0.0.0.0.0.0.0.0",
            "close"
        ]
        expect(mac.log, wanted, "Row 1 sends one key through each path")
        expect(runner.control, .passed(layout: "ABC"), "Row 1 passes with 1 character through each path")
        expect(runner.words, ["1 (a)", "1 (a)"], "Row 1 records both characters")
        let conditions = ["ABC, after nothing", "ABC, after open 1"]
        expect(runner.results.map(\.conditions), conditions, "The conditions come directly before each key")
        for path in ProbePath.allCases {
            let silent = SimulatedMac()
            silent.typesThrough = [path]
            let other = ProbeRunner(mac: silent)
            _ = await other.runEach(.textField)
            expect(other.control, .failed, "Row 1 needs both paths, not only \(path.rawValue)")
            await expect(other.runEach(.secureField).count, 2, "No row runs after a failed row 1")
        }
    }

    static func checkEachRow() async {
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        let sameLayout = Array(repeating: "Choose a second keyboard layout first.", count: 2)
        await expect(runner.runEach(.secondLayout), sameLayout, "Row 6 needs a second layout")
        let noID = ["Start the script with --gamepad-id."]
        await expect(runner.runEach(.permittedGamepad), noID, "Row 12 needs an ID")
        mac.layout = "French"
        mac.permittedGamepad = .gamepad(vendorID: 77, productID: 88)
        for row in ProbeRow.allCases.dropFirst() {
            mac.log = []
            await expect(runner.runEach(row), [], "Row \(row.rawValue) runs")
            expect(mac.openDevices, 0, "Row \(row.rawValue) leaves no device")
            let events = mac.log.filter { $0.hasSuffix("down") }.count
            let expectedEvents = row.paths.contains(.event) && row != .stoppedProcess ? 1 : 0
            expect(events, expectedEvents, "Row \(row.rawValue) posts one key")
            let sent = mac.log.filter { $0.hasPrefix("send") }
            let expectedReports = [.stoppedProcess: 0, .gameInput: 4, .permittedGamepad: 0][row] ?? 2
            expect(sent.count, expectedReports, "Row \(row.rawValue) sends its reports")
            let isEachSecondZero = sent.enumerated().allSatisfy { index, report in
                index.isMultiple(of: 2) != report.dropFirst(5).allSatisfy { "0.".contains($0) }
            }
            expect(isEachSecondZero, true, "Row \(row.rawValue) sends the all-zero report after each other report")
            expect(
                mac.log.filter { $0.hasPrefix("ask") }.count,
                [2, 3, 5, 7].contains(row.rawValue) ? 2 : 0,
                "Row \(row.rawValue) asks the person"
            )
        }
        expect(mac.log, ["open 77", "close"], "Row 12 connects with the given ID and sends no report")
        let stopped = runner.results.filter { $0.part.row == .stoppedProcess }.map(\.outcome.words)
        expect(stopped, ["0, the key stayed down", "0, the key stayed down"], "Row 9 records the state of the key")
        expect(runner.results.count, 22, "Each part has its result")
    }

    static func checkSavedParts() async {
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        mac.unreachable = [.virtual]
        mac.log = []
        let notes = await runner.runEach(.lockScreen)
        let cause = "not measured, because the Mac did not lock in 60 seconds"
        expect(notes, ["Part 2 is \(cause). Start it again."], "A part names why it did not start")
        expect(mac.log.last, "prepare Virtual HID", "A part that is not ready sends nothing")
        expect(Array(runner.words.suffix(2)), ["1 dot", cause], "A finished part 1 stays when part 2 does not start")
        mac.unreachable = []
        _ = await runner.run(ProbePart(row: .lockScreen, path: .virtual))
        let both = Array(runner.words.suffix(2))
        expect(both, ["1 dot", "1 dot"], "Part 2 starts alone, and its result replaces the cause")
        mac.unreachable = [.event]
        let kept = ["Part 1 is \(cause). The earlier result stays."]
        await expect(runner.runEach(.lockScreen), kept, "A part that does not start again says so")
        expect(runner.words.contains(cause), false, "A cause never replaces a result")
        await expect(runner.runEach(.textField), kept, "Also row 1 keeps its result")
        expect(runner.control, .passed(layout: "ABC"), "Row 1 stays passed")
    }

    static func checkWords() {
        for part in ProbeRow.allCases.flatMap(\.parts) {
            let button = "Click Start Part \(part.number)."
            expect(part.instruction.contains(button), true, "Each part names its button")
            let place = "part \(part.number) of \(part.row.paths.count)"
            expect(part.step.contains(place), true, "Each step names its part")
            expect(part.step.contains("Click Start"), false, "A part that runs names no start button")
        }
    }

    static func checkProblems() async {
        let refusing = SimulatedMac()
        refusing.refusesDownReports = true
        _ = await ProbeRunner(mac: refusing).runEach(.textField)
        expect(
            refusing.log.suffix(2),
            ["send 0.0.0.0.0.0.0.0", "close"],
            "A refused report still gets the all-zero report"
        )
        expect(refusing.openDevices, 0, "A refused report leaves no device")

        let staying = SimulatedMac()
        staying.removesDevices = false
        let runner = ProbeRunner(mac: staying)
        _ = await runner.runEach(.textField)
        expect(
            runner.words.last,
            "1 (a), the device stayed after close",
            "The report names a device that stays"
        )
        expect(runner.control, .failed, "A device that stays makes the run not valid")

        let without = SimulatedMac()
        without.makesDevices = false
        let other = ProbeRunner(mac: without)
        _ = await other.runEach(.textField)
        expect(other.words.last, "0, no device", "The report names a missing device")
    }

    static func checkObstacle() async {
        let mac = SimulatedMac()
        mac.obstacle = "another window took the keyboard"
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        expect(mac.log, ["open 1", "close"], "No key goes to another window")
        let wanted = Array(repeating: "0, another window took the keyboard", count: 2)
        expect(runner.words, wanted, "The report names the obstacle")
        expect(runner.control, .failed, "An obstacle makes row 1 fail")
        mac.obstacle = nil
        _ = await runner.runEach(.textField)
        expect(runner.control, .passed(layout: "ABC"), "Row 1 can run again after an obstacle")
        mac.obstacle = "the display was on"
        mac.log = []
        _ = await runner.runEach(.stoppedProcess)
        expect(mac.log, [], "Row 9 starts no second process with an obstacle")
    }

    static func checkOrderWithAnswers() async {
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        mac.log = []
        _ = await runner.runEach(.lockScreen)
        let wanted = [
            "prepare CGEventPost", "event letterA down", "event letterA up", "ask CGEventPost",
            "prepare Virtual HID", "open 1", "send 0.0.4.0.0.0.0.0", "send 0.0.0.0.0.0.0.0", "close", "ask Virtual HID"
        ]
        expect(mac.log, wanted, "A person answers for one path before the next path starts")
    }

    static func checkReference() {
        let path = CommandLine.arguments.dropFirst().first ?? ""
        let text = (try? String(contentsOf: URL(filePath: path), encoding: .utf8)) ?? ""
        for row in ProbeRow.allCases {
            expect(
                text.contains("\n| \(row.rawValue) | \(row.target) |"),
                true,
                "The reference has row \(row.rawValue)"
            )
        }
    }

    static func checkReport() {
        let result = ProbeResult(
            part: ProbePart(row: .lockScreen, path: .virtual),
            outcome: .measured(.nothingToSee, answer: "1 dot", problem: nil),
            layout: "ABC",
            conditions: "ABC"
        )
        let lines = ProbeReport.text(results: [result], control: .open, facts: ["macOS 27"])
            .components(separatedBy: "\n")
        expect(lines.first, "Row 1 is not complete, so this run is not valid.", "The report says when it is not valid")
        expect(lines.filter { $0.hasPrefix("| ") }.count, 13, "The report has 12 rows")
        expect(lines.contains("| 2 | Lock Screen | not measured | 1 dot |"), true, "A result goes into its cell")
        let noEvent = lines.filter { $0.hasPrefix("| 1") && $0.contains("| not possible | not measured |") }
        expect(noEvent.count, 2, "A gamepad has no event path")
    }
}
