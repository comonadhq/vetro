import AskEngine
import Foundation

public enum DeicticCue: Equatable, Sendable {
    case thisItem
    case theseItems
    case here
    case thatOne

    public var word: String {
        switch self {
        case .thisItem: "this"
        case .theseItems: "these"
        case .here: "here"
        case .thatOne: "that one"
        }
    }

    public static func detect(in text: String) -> Self? {
        let plain = FollowUp.withoutOpening(text)
        guard !plain.isEmpty,
              SpokenEntry(plain)?.isDefinite != true,
              !plain.contains(where: { ["\"", "“", "”", "„", "«", "»", "「", "」", "『", "』"].contains($0) })
        else { return nil }
        let folded = plain.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        if folded.contains(/\b(?:these|diese|ces|estos|estas|questi|queste|estes|estas)\b/)
            || folded.contains("これら") || folded.contains("이것들") || folded.contains("这些") || folded.contains("這些") {
            return .theseItems
        }
        if folded.contains(/\b(?:here|hier|ici|aqui|qui|aqui|здесь|тут)\b/)
            || folded.contains("ここ") || folded.contains("여기") || folded.contains("这里") || folded.contains("這裡") {
            return .here
        }
        if folded.contains(/\bthat one\b/) {
            return .thatOne
        }
        if folded.contains(/\b(?:this|dieses|dieser|diese|ceci|cela|esto|questa|questo|isto|это)\b/)
            || folded.contains("これ") || folded.contains("이것") || folded.contains("这个") || folded.contains("這個") {
            return .thisItem
        }
        return nil
    }
}

public struct GroundingPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct GroundingSnapshot: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case hostPointer
        case clientTouch
        case finderSelection
        case focusedWindow
    }

    public let cue: DeicticCue
    public let appName: String
    public let bundleID: String
    public let windowTitle: String?
    public let point: GroundingPoint?
    public let controlName: String?
    public let selectionSummary: String?
    public let source: Source
    public let capturedAt: ContinuousClock.Instant

    public init(
        cue: DeicticCue,
        appName: String,
        bundleID: String,
        windowTitle: String?,
        point: GroundingPoint?,
        controlName: String? = nil,
        selectionSummary: String? = nil,
        source: Source,
        capturedAt: ContinuousClock.Instant = .now
    ) {
        self.cue = cue
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.point = point
        self.controlName = controlName
        self.selectionSummary = selectionSummary
        self.source = source
        self.capturedAt = capturedAt
    }

    public var subtitle: String {
        let target: String = if let controlName, !controlName.isEmpty {
            controlName
        } else if let selectionSummary, !selectionSummary.isEmpty {
            selectionSummary
        } else if source == .clientTouch {
            "Touch point"
        } else if let windowTitle, !windowTitle.isEmpty {
            windowTitle
        } else {
            appName
        }
        let place = target == appName ? appName : "\(target) in \(appName)"
        return "“\(cue.word)” → \(place)"
    }

    public func matches(bundleID currentBundleID: String, windowTitle currentWindowTitle: String?) -> Bool {
        guard bundleID == currentBundleID else { return false }
        if let windowTitle, let currentWindowTitle {
            return windowTitle == currentWindowTitle
        }
        return true
    }

    public func withControlName(_ name: String?) -> Self {
        Self(
            cue: cue,
            appName: appName,
            bundleID: bundleID,
            windowTitle: windowTitle,
            point: point,
            controlName: name,
            selectionSummary: selectionSummary,
            source: source,
            capturedAt: capturedAt
        )
    }
}

public enum GroundingAnchorPicker {
    public static let maxClientTouchAge = Duration.seconds(5)

    public struct Choice: Equatable, Sendable {
        public let point: GroundingPoint
        public let source: GroundingSnapshot.Source

        public init(point: GroundingPoint, source: GroundingSnapshot.Source) {
            self.point = point
            self.source = source
        }
    }

    public static func pick(
        hostPointer: GroundingPoint?,
        hostMovedAt: ContinuousClock.Instant?,
        clientTouch: GroundingPoint?,
        clientTouchedAt: ContinuousClock.Instant?,
        now: ContinuousClock.Instant = .now
    ) -> Choice? {
        if let clientTouch, let clientTouchedAt,
           clientTouchedAt.duration(to: now) <= maxClientTouchAge {
            if let hostMovedAt, hostMovedAt > clientTouchedAt, let hostPointer {
                return Choice(point: hostPointer, source: .hostPointer)
            }
            return Choice(point: clientTouch, source: .clientTouch)
        }
        return hostPointer.map { Choice(point: $0, source: .hostPointer) }
    }
}
