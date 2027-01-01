import Foundation

enum MessageKind: Int, CaseIterable, Comparable, Sendable {
    case approvalAsks
    case fingerStep
    case jobAsks
    case microphoneAsks
    case approvalWaits
    case askRuns
    case unlockNotice
    case passwordFillNotice
    case biometricReconfirm
    case inputBlock
    case macPrompt
    case passwordField
    case surfaceNotice
    case displayFitted
    case approvalResult
    case askEnded
    case jobEnded
    case menuNotice
    case fileTransfer
    case openMicrophone
    case dictation
    case clipboard
    case hostClipboard
    case power
    case hostUpdate
    case controllerOffer
    case pencilOffer
    case jobRuns
    case awayAccess
    case guide
    case pictureMode

    static func < (first: Self, second: Self) -> Bool {
        first.rawValue < second.rawValue
    }

    var needsAnswer: Bool {
        switch self {
        case .approvalAsks, .fingerStep, .jobAsks, .microphoneAsks: true
        default: false
        }
    }

    var isShort: Bool {
        switch self {
        case .approvalWaits, .askRuns, .jobRuns, .fileTransfer, .openMicrophone, .pictureMode, .guide: true
        default: false
        }
    }

    func staysInReach(below top: Self) -> Bool {
        switch self {
        case .unlockNotice, .passwordFillNotice, .biometricReconfirm, .askRuns, .askEnded, .openMicrophone,
             .pictureMode: true
        case .approvalResult, .jobEnded: !top.needsAnswer
        default: false
        }
    }
}

struct MessagePlan: Equatable, Sendable {
    let shown: MessageKind?
    let below: [MessageKind]
    let waiting: [MessageKind]

    init(_ open: Set<MessageKind>) {
        let order = open.sorted()
        guard let top = order.first else {
            (shown, below, waiting) = (nil, [], [])
            return
        }
        shown = top
        below = order.dropFirst().filter { $0.staysInReach(below: top) }
        waiting = order.dropFirst().filter { !$0.staysInReach(below: top) }
    }

    var visible: [MessageKind] {
        (shown.map { [$0] } ?? []) + below
    }
}

struct MessageID: Hashable, Sendable {
    let kind: MessageKind
    let key: String
}

struct OpenMessage: Equatable, Identifiable, Sendable {
    let id: MessageID
    let words: String?
    let endsByItself: Bool

    init(_ kind: MessageKind, key: String = "", words: String?, endsByItself: Bool = false) {
        id = MessageID(kind: kind, key: key)
        self.words = words
        self.endsByItself = endsByItself
    }
}

struct MessageVoice: Equatable, Sendable {
    private var spoken: Set<MessageID> = []

    mutating func take(_ visible: [OpenMessage], of open: [OpenMessage]) -> [String] {
        spoken.formIntersection(open.map(\.id))
        return visible.filter { spoken.insert($0.id).inserted }.compactMap(\.words)
    }
}

enum MessagePlace: Equatable, Sendable {
    case workspace(isCovered: Bool, showsGuide: Bool)
    case page
    case panel

    var showsBlockedPanel: Bool {
        switch self {
        case let .workspace(isCovered, _): !isCovered
        case .page, .panel: false
        }
    }

    func takes(_ kind: MessageKind) -> Bool {
        switch self {
        case let .workspace(isCovered, showsGuide):
            isCovered ? !Self.answers.contains(kind) && kind != .guide : showsGuide || kind != .guide
        case .page:
            Self.approvals.contains(kind) || kind == .jobAsks || kind == .jobEnded
        case .panel:
            Self.approvals.contains(kind)
        }
    }

    private static let approvals: Set<MessageKind> = [.approvalAsks, .approvalWaits, .approvalResult]

    private static let answers = approvals.union([
        .fingerStep, .askRuns, .askEnded, .jobAsks, .jobEnded, .jobRuns
    ])
}
