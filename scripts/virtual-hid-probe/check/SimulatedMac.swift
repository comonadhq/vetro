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
        if report != kind.allUpReport { kind == .mouse ? mac.move() : mac.type(.virtual) }
    }

    func close() async -> Bool {
        mac.log.append("close")
        mac.openDevices -= 1
        return mac.removesDevices
    }
}

@MainActor
final class SimulatedSecondProcess: ProbeSecondProcess {
    private let mac: SimulatedMac

    init(mac: SimulatedMac) {
        self.mac = mac
    }

    func press() async -> Bool {
        mac.log.append("press")
        if mac.pressesInSecondProcess { mac.type(.virtual) }
        return mac.pressesInSecondProcess
    }

    func stop() async {
        mac.log.append("stop")
    }
}

@MainActor
final class SimulatedMac: ProbeMac {
    var hasEntitlement = true
    var canPostEvents = true
    var layout = "ABC"
    var isThere: (ProbePart, Duration) -> Bool = { _, _ in true }
    var isWindowFree: (Duration) -> Bool = { _ in true }
    var ownerOfPasswordField: String?
    var permittedGamepad: ProbeDeviceKind?
    var makesDevices = true
    var refusesDownReports = false
    var removesDevices = true
    var typesThrough: Set<ProbePath> = [.event, .virtual]
    var strayMoves = 0
    var isMouseSeen = true
    private var moves = 0
    var startsSecondProcess = true
    var pressesInSecondProcess = true
    var openDevices = 0
    var log: [String] = []
    var keyTimes: [Duration] = []
    var readyTimes: [Duration] = []
    private var typed = ""
    private var readied: Duration?
    private var arranged: (part: ProbePart, time: Duration)?
    private var now = Duration.zero

    func type(_ path: ProbePath) {
        if let arranged { keyTimes.append(now - arranged.time) }
        if typesThrough.contains(path) { typed += "a" }
    }

    func getReady(for part: ProbePart) {
        log.append("ready \(part.path.rawValue)")
        readied = now
    }

    func begin(_ part: ProbePart) {
        if let readied { readyTimes.append(now - readied) }
        readied = nil
        arranged = (part, now)
        if part.row.needsAnswer { log.append("begin \(part.path.rawValue)") }
    }

    func look() -> ProbeSurroundings {
        strayMoves += 1
        var surroundings = ProbeSurroundings(ownerOfPasswordField: ownerOfPasswordField, frontApp: log.last ?? "none")
        if let readied {
            surroundings.isProbeInFront = isWindowFree(now - readied)
            surroundings.hasCursor = true
            return surroundings
        }
        guard let arranged, isThere(arranged.part, now - arranged.time) else { return surroundings }
        surroundings.isLocked = arranged.part.row == .lockScreen
        surroundings.isDisplayDark = arranged.part.row == .darkDisplay
        if arranged.part.row.needsNewPasswordField { surroundings.ownerOfPasswordField = "SecurityAgent" }
        surroundings.isProbeInFront = true
        surroundings.hasCursor = true
        return surroundings
    }

    func playSound() {
        log.append("sound")
        strayMoves += 1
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
        move()
    }

    func move() {
        if isMouseSeen { moves += 1 }
    }

    func startSecondProcess(_ path: ProbePath) async -> (any ProbeSecondProcess)? {
        log.append("start \(path.rawValue)")
        return startsSecondProcess ? SimulatedSecondProcess(mac: self) : nil
    }

    func keyAfterTheStop() async -> String {
        "the key stayed down"
    }

    func takeSight(of row: ProbeRow) -> ProbeSight {
        defer { (typed, moves, strayMoves) = ("", 0, 0) }
        if row == .gameInput { return .counted("\(typed.count) key presses, \(moves + strayMoves) mouse moves") }
        return row == .lockScreen ? .nothingToSee : .typed(typed)
    }

    func ask(_ part: ProbePart) async -> String {
        log.append("ask \(part.path.rawValue)")
        arranged = nil
        return "1 dot"
    }

    func pause(_ duration: Duration) async {
        now += duration
    }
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
