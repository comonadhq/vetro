import CoreGraphics
import Foundation

struct FitFacts: Equatable, Sendable {
    static let sessionLimit = 3
    static let smallestText: CGFloat = 8
    private static let textOnTheMac: CGFloat = 13

    var isOn: Bool
    var isBlocked: Bool
    var hasDisplay: Bool
    var isPracticeOver: Bool
    var earlierSessions: Int
    var pictureWidth: CGFloat
    var macWidth: CGFloat

    var showsPill: Bool {
        isOn && !isBlocked && !hasDisplay && isPracticeOver && earlierSessions < Self.sessionLimit
            && pictureWidth > 0 && macWidth > 0
            && Self.textOnTheMac * pictureWidth / macWidth < Self.smallestText
    }
}

struct FitOfferMemory: Equatable, Sendable {
    static let switchKey = "uk.co.comonad.vetro.client.fitOffer"
    static let sessionsKey = "uk.co.comonad.vetro.client.fitOfferSessions"

    var isOn = false
    var sessions = 0
    var counted: UUID?

    static func load(from defaults: UserDefaults?) -> Self {
        Self(
            isOn: defaults?.bool(forKey: switchKey) ?? false,
            sessions: defaults?.integer(forKey: sessionsKey) ?? 0
        )
    }

    func save(to defaults: UserDefaults?) {
        defaults?.set(sessions, forKey: Self.sessionsKey)
    }

    func earlierSessions(than session: UUID) -> Int {
        counted == session ? sessions - 1 : sessions
    }

    mutating func count(_ session: UUID) -> Bool {
        guard counted != session else {
            return false
        }
        (sessions, counted) = (sessions + 1, session)
        return true
    }
}

enum FitPillContent: Equatable, Sendable {
    case offer
    case working
}

extension WorkspaceStore {
    var fitPill: FitPillContent? {
        guard productivity.fitOffer.isOn else {
            return nil
        }
        let fitting = deviceDisplay.fitting
        if fitting.isWorking, fitting.plan?.start == .person {
            return .working
        }
        return fitFacts.showsPill ? .offer : nil
    }

    private var fitFacts: FitFacts {
        FitFacts(
            isOn: productivity.fitOffer.isOn,
            isBlocked: block(of: .vetroDisplay) != nil,
            hasDisplay: isVetroDisplayOn || deviceDisplay.choice.isOn,
            isPracticeOver: touchAndToolbar.hasEndedPractice && visibleGuideCard == nil,
            earlierSessions: productivity.fitOffer.earlierSessions(than: activeSessionToken),
            pictureWidth: shownPictureSize.width,
            macWidth: shownDisplayWidth
        )
    }

    private var shownDisplayWidth: CGFloat {
        guard case let .connected(_, displays, _) = connectionState,
              let display = displays.first(where: { $0.id == activeDisplayID })
        else {
            return 0
        }
        return CGFloat(display.width)
    }

    func fitOfferShown() {
        var offer = productivity.fitOffer
        if offer.count(activeSessionToken) {
            productivity.fitOffer = offer
            offer.save(to: productivityConfig.toolbarDefaults)
        }
    }
}
