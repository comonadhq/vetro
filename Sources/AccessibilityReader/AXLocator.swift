import AskEngine
import CoreGraphics
import Foundation

public struct AXLocator: Equatable, Hashable, Codable, Sendable {
    public struct NormalizedPoint: Equatable, Hashable, Codable, Sendable {
        public let x: Double
        public let y: Double

        public init(x: Double, y: Double) {
            self.x = min(max(x, 0), 1)
            self.y = min(max(y, 0), 1)
        }

        public func distance(to other: Self) -> Double {
            hypot(x - other.x, y - other.y)
        }
    }

    public let role: String
    public let subrole: String?
    public let identifier: String?
    public let title: String
    public let help: String
    public let placeholder: String
    public let ancestorRoles: [String]
    public let normalizedPosition: NormalizedPoint?

    public init(
        role: String,
        subrole: String? = nil,
        identifier: String? = nil,
        title: String = "",
        help: String = "",
        placeholder: String = "",
        ancestorRoles: [String] = [],
        normalizedPosition: NormalizedPoint? = nil
    ) {
        self.role = role
        self.subrole = subrole
        self.identifier = Self.cleanOptional(identifier)
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.help = help.trimmingCharacters(in: .whitespacesAndNewlines)
        self.placeholder = placeholder.trimmingCharacters(in: .whitespacesAndNewlines)
        self.ancestorRoles = Array(ancestorRoles.suffix(6))
        self.normalizedPosition = normalizedPosition
    }

    private static func cleanOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

public enum AXLocatorMatch: Equatable, Sendable {
    case unique(ScreenControl, score: Int)
    case ambiguous([ScreenControl], score: Int)
    case none
}

public enum AXLocatorMatcher {
    public static let minimumScore = 50
    public static let relocationScore = 60
    public static let tieMargin = 10

    public static func score(locator: AXLocator, against candidate: AXLocator) -> Int? {
        guard locator.role == candidate.role, locator.subrole == candidate.subrole else {
            return nil
        }
        var total = 0
        if let wanted = locator.identifier, let actual = candidate.identifier {
            guard wanted == actual else { return nil }
            total += 50
        }
        total += titleScore(wanted: locator.title, actual: candidate.title)
        if !locator.help.isEmpty, fold(locator.help) == fold(candidate.help) {
            total += 20
        }
        if !locator.placeholder.isEmpty, fold(locator.placeholder) == fold(candidate.placeholder) {
            total += 15
        }
        total += ancestorScore(wanted: locator.ancestorRoles, actual: candidate.ancestorRoles)
        if let wantedPoint = locator.normalizedPosition, let actualPoint = candidate.normalizedPosition {
            let dist = wantedPoint.distance(to: actualPoint)
            if dist <= 0.05 {
                total += 15
            } else if dist <= 0.12 {
                total += 10
            } else if dist <= 0.25 {
                total += 5
            }
        }
        return total >= minimumScore ? total : nil
    }

    private static func titleScore(wanted: String, actual: String) -> Int {
        let foldedWanted = fold(wanted)
        let foldedActual = fold(actual)
        guard !foldedWanted.isEmpty, !foldedActual.isEmpty else { return 0 }
        if foldedWanted == foldedActual { return 35 }
        let strippedWanted = stripPunctuation(foldedWanted)
        let strippedActual = stripPunctuation(foldedActual)
        guard strippedWanted.count >= 3, strippedActual.count >= 3 else { return 0 }
        if strippedWanted == strippedActual { return 30 }
        if strippedActual.hasPrefix(strippedWanted) || strippedWanted.hasPrefix(strippedActual) { return 15 }
        return 0
    }

    private static func ancestorScore(wanted: [String], actual: [String]) -> Int {
        guard !wanted.isEmpty, !actual.isEmpty else { return 0 }
        if wanted == actual { return 20 }
        if wanted.count >= 2, actual.count >= 2, Array(wanted.suffix(2)) == Array(actual.suffix(2)) {
            return 10
        }
        return wanted.last == actual.last ? 5 : 0
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripPunctuation(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
    }
}

public extension ScreenLook {
    func locator(for control: ScreenControl) -> AXLocator? {
        guard parts.indices.contains(control.id), reading.controls.contains(control) else { return nil }
        let part = parts[control.id]
        let ancestors = ancestorRoles.indices.contains(control.id) ? ancestorRoles[control.id] : []
        let normalized: AXLocator.NormalizedPoint? = if let partFrame = part.frame,
                                                        let win = windowFrame,
                                                        win.width > 0,
                                                        win.height > 0 {
            AXLocator.NormalizedPoint(
                x: (partFrame.midX - win.minX) / win.width,
                y: (partFrame.midY - win.minY) / win.height
            )
        } else {
            nil
        }
        return AXLocator(
            role: part.role,
            subrole: part.subrole,
            identifier: part.identifier,
            title: part.title,
            help: part.axHelp,
            placeholder: part.placeholder,
            ancestorRoles: ancestors,
            normalizedPosition: normalized
        )
    }

    func match(_ locator: AXLocator) -> AXLocatorMatch {
        match(locator) { _, _ in true }
    }

    internal func match(
        _ locator: AXLocator,
        where include: (ScreenControl, AXLocator) -> Bool
    ) -> AXLocatorMatch {
        var ranked: [(control: ScreenControl, score: Int)] = []
        for control in reading.controls {
            guard let candidate = self.locator(for: control),
                  include(control, candidate),
                  let score = AXLocatorMatcher.score(locator: locator, against: candidate)
            else { continue }
            ranked.append((control, score))
        }
        guard !ranked.isEmpty else { return .none }
        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.control.id < rhs.control.id
        }
        let best = ranked[0]
        if ranked.count > 1, best.score - ranked[1].score < AXLocatorMatcher.tieMargin {
            let tied = ranked.filter { best.score - $0.score < AXLocatorMatcher.tieMargin }.map(\.control)
            return .ambiguous(tied, score: best.score)
        }
        return .unique(best.control, score: best.score)
    }
}
