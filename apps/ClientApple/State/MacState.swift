import Foundation
import NetworkAdapters

enum MacCondition: String, Equatable, Sendable {
    case awake
    case locked
    case asleep

    fileprivate var freshSeconds: Int64 {
        switch self {
        case .awake, .locked: 300
        case .asleep: 1800
        }
    }

    init?(_ powerState: WidgetHostPowerState) {
        switch powerState {
        case .awake: self = .awake
        case .locked: self = .locked
        case .asleep: self = .asleep
        case .unknown: return nil
        }
    }
}

struct MacBattery: Equatable, Sendable {
    let percent: Int
    let isCharging: Bool
}

struct BatterySample: Equatable, Sendable {
    static let freshSeconds: Int64 = 300

    let battery: MacBattery
    let atUnixSeconds: Int64

    func shown(at now: Int64) -> MacBattery? {
        (0 ..< Self.freshSeconds).contains(now - atUnixSeconds) ? battery : nil
    }
}

struct MacFact: Equatable, Sendable {
    let condition: MacCondition
    let atUnixSeconds: Int64
    var sample: BatterySample?

    func isFresh(at now: Int64) -> Bool {
        (0 ..< condition.freshSeconds).contains(now - atUnixSeconds)
    }
}

enum MissedMac: Int, Comparable, Sendable {
    case noAnswer
    case noAnswerHere
    case awayFromItsWiFi
    case outOfReach
    case noNetwork
    case refused
    case needsSignIn

    static func < (first: Self, second: Self) -> Bool {
        first.rawValue < second.rawValue
    }

    func named(isOnlyLocal: Bool, network: NetworkPathKind?) -> Self {
        guard self == .noAnswer, isOnlyLocal else {
            return self
        }
        return network == .cellular ? .awayFromItsWiFi : .noAnswerHere
    }
}

enum MacAnswer: Equatable, Sendable {
    case awake
    case missed(MissedMac)

    init(_ status: RouteDiagnosticStatus) {
        self = switch status {
        case .reachable, .authFailed(.hostRejectedClientKey), .unreachable(.hostBusy),
             .unreachable(.differentAppVersion), .unreachable(.pairedDevicesUnreadable):
            .awake
        case .authFailed(.cloudflareAccessSignInRequired): .missed(.needsSignIn)
        case .authFailed(.cloudflareAccessDenied): .missed(.refused)
        case .peerDeniedByHost, .unreachable(.tailnetNodeNotRunning): .missed(.outOfReach)
        case .authFailed(.hostIdentityMismatch), .authFailed(.quickTunnelApprovalDenied), .unreachable:
            .missed(.noAnswer)
        }
    }

    static func best(_ first: Self, _ second: Self) -> Self {
        guard case let .missed(one) = first, case let .missed(other) = second else {
            return .awake
        }
        return .missed(max(one, other))
    }
}

struct MissedMacChecks: Equatable, Sendable {
    private static let waits: [Int64] = [30, 60, 120, 300]

    let count: Int
    var reason = MissedMac.noAnswer
    let atUnixSeconds: Int64

    func isOver(at now: Int64) -> Bool {
        !(0 ..< Self.waits[min(count, Self.waits.count) - 1]).contains(now - atUnixSeconds)
    }

    static func next(after missed: Self?, reason: MissedMac, at now: Int64) -> Self {
        Self(count: (missed?.count ?? 0) + 1, reason: reason, atUnixSeconds: now)
    }
}

enum MacState: Equatable, Sendable {
    case known(MacCondition, battery: MacBattery?)
    case checking
    case missed(MissedMac)

    static func of(fact: MacFact?, missed: MissedMacChecks?, isRouteStarting: Bool = false, now: Int64) -> Self {
        if let fact, fact.isFresh(at: now) {
            return .known(fact.condition, battery: fact.sample?.shown(at: now))
        }
        guard let missed, !(isRouteStarting && missed.count == 1) else {
            return .checking
        }
        return .missed(missed.reason)
    }

    var isOutOfTouch: Bool {
        switch self {
        case .missed(.noAnswer), .missed(.noAnswerHere), .missed(.awayFromItsWiFi), .missed(.outOfReach): true
        case .known, .checking, .missed(.noNetwork), .missed(.refused), .missed(.needsSignIn): false
        }
    }

    var isUnlikelyToAnswer: Bool {
        if case .known(.asleep, _) = self { true } else { isOutOfTouch }
    }

    static func needsCheck(fact: MacFact?, missed: MissedMacChecks?, now: Int64) -> Bool {
        guard fact?.isFresh(at: now) != true else {
            return false
        }
        return missed?.isOver(at: now) ?? true
    }
}

enum MacOrder {
    static let recentSeconds: Int64 = 300

    static func sorted(
        _ macs: [PairedHostRecord],
        waiting: Set<String>,
        sessionEnds: [String: Int64],
        now: Int64
    ) -> [PairedHostRecord] {
        func recentEnd(_ mac: PairedHostRecord) -> Int64? {
            sessionEnds[mac.publicKeyHex].flatMap { (0 ..< recentSeconds).contains(now - $0) ? $0 : nil }
        }
        let first = macs.filter { waiting.contains($0.publicKeyHex) }
        let rest = macs.filter { !waiting.contains($0.publicKeyHex) }
        let recent = rest.compactMap { mac in recentEnd(mac).map { (mac: mac, end: $0) } }
            .enumerated()
            .sorted { ($1.element.end, $0.offset) < ($0.element.end, $1.offset) }
            .map(\.element.mac)
        return first + recent + rest.filter { recentEnd($0) == nil }
    }
}
