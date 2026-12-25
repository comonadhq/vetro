import Foundation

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
        await checkStoppedProcess()
        await checkSecondProcess()
        await checkWaiting()
        await checkGameInput()
        await checkWindowFirst()
        await checkOpenPasswordField()
        checkSurroundings()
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
        let arguments = ProbeArguments(["probe", "--report", "/tmp/a report", "--gamepad-id", "0x4d:0x5"])
        expect(arguments.report, URL(filePath: "/tmp/a report"), "The report goes to the given file")
        expect(arguments.gamepad, .gamepad(vendorID: 0x4D, productID: 5), "The device ID is hexadecimal")
        expect(arguments.gamepadWords, "Row 12 uses the device ID 0x004d:0x0005", "The report shows the device ID")
        for wrong in ["0x4d", "1118:736", "0x4d:5"] {
            expect(ProbeArguments(["probe", "--gamepad-id", wrong]).gamepad, nil, "\(wrong) is no ID")
        }
        expect(ProbeArguments(["probe"]).gamepadWords, "Row 12 has no device ID", "The report says when no ID exists")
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
                "Row 1 must first type 1 character in each part.",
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
            "sound",
            "open 1",
            "send 0.0.4.0.0.0.0.0",
            "send 0.0.0.0.0.0.0.0",
            "close",
            "sound"
        ]
        expect(mac.log, wanted, "Row 1 sends one key through each path")
        expect(runner.control, .passed(layout: "ABC"), "Row 1 passes with 1 character through each path")
        expect(runner.words, ["1 (a)", "1 (a)"], "Row 1 records both characters")
        let conditions = ["none", "open 1"].map {
            "ABC, locked false, display dark false, password field of no app, in front \($0)"
        }
        expect(runner.results.map(\.conditions), conditions, "The conditions come directly before each key")
        mac.layout = "French"
        _ = await runner.run(ProbePart(row: .textField, path: .virtual))
        let layouts = "The 2 parts of row 1 used different keyboard layouts."
        expect(runner.control, .failed(cause: layouts), "Row 1 needs one layout for both parts")
        let refusal = await runner.runEach(.secureField).first
        let help = "\(layouts) Do row 1 again. When it fails again, quit the app. The report then says what is wrong."
        expect(refusal, help, "The window names the cause of a failed row 1")
        let text = ProbeReport.text(results: runner.results, control: runner.control, facts: [])
        expect(text.hasPrefix("\(layouts) So this run is not valid."), true, "The report names the same cause")
        for path in ProbePath.allCases {
            let silent = SimulatedMac()
            silent.typesThrough = [path]
            let other = ProbeRunner(mac: silent)
            _ = await other.runEach(.textField)
            let count = ProbeControl.failed(cause: "Row 1 did not type 1 character in each part.")
            expect(other.control, count, "Row 1 needs both paths, not only \(path.rawValue)")
            let notes = await other.runEach(.secureField)
            expect(notes.map { $0.contains("quit the app") }, [true, true], "A failed row 1 says what to do")
        }
    }

    static func checkEachRow() async {
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        let sameLayout = Array(repeating: "Choose a second keyboard layout first.", count: 2)
        await expect(runner.runEach(.secondLayout), sameLayout, "Row 6 needs a second layout")
        let noID = [
            "Row 12 needs a device ID. Quit the app, do step 4 again and copy the full line that it prints. "
                + "When that line has no --gamepad-id, leave row 12 out."
        ]
        await expect(runner.runEach(.permittedGamepad), noID, "Row 12 needs an ID")
        mac.layout = "French"
        let firstLayout = Array(repeating: "Choose the keyboard layout of row 1 again.", count: 2)
        await expect(runner.runEach(.secureField), firstLayout, "Only row 6 uses the second layout")
        mac.permittedGamepad = .gamepad(vendorID: 77, productID: 88)
        for row in ProbeRow.allCases.dropFirst() {
            mac.log = []
            mac.layout = row == .secondLayout ? "French" : "ABC"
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
        expect(mac.log, ["open 77", "close", "sound"], "Row 12 connects with the given ID and sends no report")
        expect(runner.results.count, 22, "Each part has its result")
    }

    static func checkSavedParts() async {
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        mac.isThere = { part, _ in part.path != .virtual }
        mac.log = []
        let notes = await runner.runEach(.lockScreen)
        let cause = "not measured, because the Mac was not locked"
        expect(notes, ["Part 2 is \(cause). Start it again."], "A part names why it did not start")
        let nothing = ["open 1", "ready Virtual HID", "begin Virtual HID", "close"]
        expect(mac.log.suffix(4), nothing[...], "A part with no target sends nothing")
        expect(Array(runner.words.suffix(2)), ["1 dot", cause], "A finished part 1 stays when part 2 does not start")
        mac.isThere = { _, _ in true }
        _ = await runner.run(ProbePart(row: .lockScreen, path: .virtual))
        let both = Array(runner.words.suffix(2))
        expect(both, ["1 dot", "1 dot"], "Part 2 starts alone, and its result replaces the cause")
        mac.isThere = { part, _ in part.path != .event }
        let kept = ["Part 1 is \(cause). The earlier result stays."]
        await expect(runner.runEach(.lockScreen), kept, "A part that does not start again says so")
        expect(runner.words.contains(cause), false, "A cause never replaces a result")
        await expect(runner.runEach(.textField).count, 1, "Part 1 of row 1 does not start again")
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
            refusing.log.suffix(3),
            ["send 0.0.0.0.0.0.0.0", "close", "sound"],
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
        let stayed = ProbeControl.failed(cause: "Row 1 had a problem: the device stayed after close.")
        expect(runner.control, stayed, "A device that stays makes the run not valid")

        let without = SimulatedMac()
        without.makesDevices = false
        let other = ProbeRunner(mac: without)
        _ = await other.runEach(.textField)
        expect(
            other.words.last,
            "not measured, because macOS made no virtual device",
            "The report names a missing device"
        )
    }

    static func checkObstacle() async {
        let mac = SimulatedMac()
        mac.isThere = { _, _ in false }
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        expect(mac.log, ["open 1", "close"], "No key goes to another window, and no sound says so")
        let wanted = Array(repeating: "not measured, because the probe window was not in front", count: 2)
        expect(runner.words, wanted, "The report names the cause")
        expect(runner.results.map(\.conditions), ["no key", "no key"], "No key has no conditions")
        expect(runner.control, .open, "Row 1 is not complete with no key")
        mac.isThere = { _, _ in true }
        _ = await runner.runEach(.textField)
        expect(runner.control, .passed(layout: "ABC"), "Row 1 can run again")
        mac.isThere = { _, _ in false }
        mac.log = []
        _ = await runner.runEach(.stoppedProcess)
        let stopped = ["start CGEventPost", "stop", "start Virtual HID", "stop"]
        expect(mac.log, stopped, "The second process gets no permission with no target")
    }

    static func checkStoppedProcess() async {
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        mac.log = []
        _ = await runner.runEach(.stoppedProcess)
        let wanted = ["start CGEventPost", "press", "sound", "start Virtual HID", "press", "sound"]
        expect(mac.log, wanted, "The app permits the key only after its look")
        let held = "1 (a), the key stayed down"
        expect(Array(runner.words.suffix(2)), [held, held], "Row 9 records the state of the key")
        mac.pressesInSecondProcess = false
        let note = await runner.runEach(.stoppedProcess).first
        let cause = "Part 1 is not measured, because the second process had no key down. The earlier result stays."
        expect(note, cause, "A refused key is no released key")
        mac.startsSecondProcess = false
        await expect(runner.runEach(.stoppedProcess).count, 2, "Row 9 says when no second process starts")
    }

    static func checkSecondProcess() async {
        let shell = URL(filePath: "/bin/sh")
        let held = "echo ready; read word; [ \"$word\" = press ] && kill -KILL $$"
        let holder = await SecondProcess(executable: shell, arguments: ["-c", held])
        await expect(holder?.press(), true, "A process that a signal stops had the key down")
        let refused = await SecondProcess(executable: shell, arguments: ["-c", "echo ready; read word; exit 1"])
        await expect(refused?.press(), false, "A process that ends alone had no key down")
        let gone = await SecondProcess(executable: shell, arguments: ["-c", "exit 1"])
        expect(gone == nil, true, "A process that is not ready gives nothing")
        let left = await SecondProcess(executable: shell, arguments: ["-c", "echo ready; exec sleep 60"])
        await left?.stop()
        await expect(left?.press(), false, "A stopped process gets no permission")
    }

    static func checkWaiting() async {
        for row in ProbeRow.allCases where row != .permittedGamepad && row != .stoppedProcess {
            let mac = SimulatedMac()
            let runner = ProbeRunner(mac: mac)
            _ = await runner.runEach(.textField)
            mac.layout = row == .secondLayout ? "French" : "ABC"
            let steady: Duration = [2, 3, 5, 10].contains(row.rawValue) ? .seconds(3) : .seconds(2)
            mac.keyTimes = []
            mac.isThere = { _, time in time >= .seconds(40) }
            _ = await runner.runEach(row)
            let late = Array(repeating: Duration.seconds(40) + steady, count: row.parts.count)
            expect(mac.keyTimes, late, "Row \(row.rawValue) sends the key when its late target is steady")
            mac.keyTimes = []
            mac.isThere = { _, time in time >= .seconds(59) }
            _ = await runner.runEach(row)
            let last = Array(repeating: Duration.seconds(59) + steady, count: row.parts.count)
            expect(mac.keyTimes, last, "Row \(row.rawValue) also uses a target that comes in the last second")
            mac.keyTimes = []
            mac.isThere = { _, time in
                (.seconds(5) ..< .seconds(6)).contains(time) || time >= .seconds(20)
            }
            _ = await runner.runEach(row)
            let again = Array(repeating: Duration.seconds(20) + steady, count: row.parts.count)
            expect(mac.keyTimes, again, "Row \(row.rawValue) starts to count again when its target goes away")
        }
    }

    static func checkGameInput() async {
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        mac.log = []
        _ = await runner.runEach(.gameInput)
        let counted = "1 key presses, 1 mouse moves"
        expect(Array(runner.words.suffix(2)), [counted, counted], "Row 8 counts only the input of the probe")
        let wanted = [
            "event letterA down", "event letterA up", "event move", "sound",
            "open 1", "open 1", "send 0.0.4.0.0.0.0.0", "send 0.0.0.0.0.0.0.0", "send 0.4.0", "send 0.0.0",
            "close", "close", "sound"
        ]
        expect(mac.log, wanted, "Row 8 has one sound for each part, after its last count")
        mac.isMouseSeen = false
        _ = await runner.runEach(.gameInput)
        let missing = "1 key presses, 0 mouse moves"
        expect(Array(runner.words.suffix(2)), [missing, missing], "Row 8 does not count the mouse of the person")
    }

    static func checkWindowFirst() async {
        for row in [ProbeRow.lockScreen, .systemPrompt, .passwordManager, .darkDisplay] {
            let mac = SimulatedMac()
            let runner = ProbeRunner(mac: mac)
            _ = await runner.runEach(.textField)
            mac.isWindowFree = { $0 >= .seconds(30) }
            _ = await runner.runEach(row)
            let closed = Array(repeating: Duration.seconds(33), count: 2)
            expect(mac.readyTimes, closed, "Row \(row.rawValue) starts after a person closes the other window")
            mac.isWindowFree = { _ in false }
            mac.log = []
            _ = await runner.runEach(row)
            let wanted = ["ready CGEventPost", "open 1", "ready Virtual HID", "close"]
            expect(mac.log, wanted, "Row \(row.rawValue) opens nothing behind another window")
        }
    }

    static func checkOpenPasswordField() async {
        for row in [ProbeRow.systemPrompt, .passwordManager] {
            let mac = SimulatedMac()
            let runner = ProbeRunner(mac: mac)
            _ = await runner.runEach(.textField)
            mac.ownerOfPasswordField = "Terminal"
            mac.log = []
            _ = await runner.runEach(row)
            expect(mac.log, [], "Row \(row.rawValue) does nothing when a password field is already open")
            let cause = "not measured, because Terminal already had a password field open"
            expect(Array(runner.words.suffix(2)), [cause, cause], "Row \(row.rawValue) names the other app")
        }
    }

    static func checkSurroundings() {
        let window = ProbeSurroundings(isProbeInFront: true, hasCursor: true)
        let behind = ProbeSurroundings(frontApp: ProbeSurroundings.keyboardAssistant)
        let noCursor = ProbeSurroundings(isProbeInFront: true)
        let locked = ProbeSurroundings(isLocked: true, ownerOfPasswordField: "loginwindow")
        let prompt = ProbeSurroundings(ownerOfPasswordField: "SecurityAgent")
        let covered = ProbeSurroundings(
            ownerOfPasswordField: "SecurityAgent",
            frontApp: ProbeSurroundings.keyboardAssistant
        )
        let dark = ProbeSurroundings(isDisplayDark: true, isProbeInFront: true, hasCursor: true)
        let darkAndLocked = ProbeSurroundings(
            isLocked: true,
            isDisplayDark: true,
            isProbeInFront: true,
            hasCursor: true
        )
        let scenes = [window, behind, noCursor, locked, prompt, covered, dark, darkAndLocked]
        let good: [ProbeRow: [ProbeSurroundings]] = [
            .lockScreen: [locked, darkAndLocked],
            .systemPrompt: [prompt],
            .passwordManager: [prompt],
            .darkDisplay: [dark]
        ]
        for row in ProbeRow.allCases {
            for scene in scenes {
                let isGood = good[row, default: [window, dark]].contains(scene)
                expect(scene.missingTarget(of: row) == nil, isGood, "Row \(row.rawValue) with \(scene)")
            }
        }
    }

    static func checkOrderWithAnswers() async {
        let mac = SimulatedMac()
        let runner = ProbeRunner(mac: mac)
        _ = await runner.runEach(.textField)
        mac.log = []
        _ = await runner.runEach(.lockScreen)
        let wanted = [
            "ready CGEventPost", "begin CGEventPost", "event letterA down", "event letterA up", "sound",
            "ask CGEventPost", "open 1", "ready Virtual HID", "begin Virtual HID",
            "send 0.0.4.0.0.0.0.0", "send 0.0.0.0.0.0.0.0", "close", "sound",
            "ask Virtual HID"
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
