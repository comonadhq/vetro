import CoreGraphics

enum DeckPose: CaseIterable, Sendable {
    case portrait
    case landscape
    case tabletop
    case iPad

    init(workspacePose: WorkspacePose, containerSize: CGSize, isRegularInBothAxes: Bool) {
        if case .tabletop = workspacePose {
            self = .tabletop
        } else if isRegularInBothAxes {
            self = .iPad
        } else if containerSize.width > containerSize.height {
            self = .landscape
        } else {
            self = .portrait
        }
    }
}

enum DeckAction: CaseIterable, Sendable {
    case inputSwitch
    case zoom
    case displayFocus
    case hideDeck
    case inputCheck
    case connectionCheck
    case signIn
    case disconnect
}

enum DeckBarItem: Hashable, Sendable {
    case shortcutSlot
    case action(DeckAction)
    case more
}

enum DeckBarEdge: Sendable {
    case aboveInput
    case belowInput
}

struct DeckContext: Equatable, Sendable {
    let pose: DeckPose
    let width: CGFloat
    let offersSignIn: Bool
}

struct DeckBar: Equatable, Sendable {
    static let roomyWidth: CGFloat = 700
    static let overflowOrder: [DeckAction] = [
        .signIn, .connectionCheck, .inputCheck, .hideDeck, .displayFocus, .inputSwitch, .zoom
    ]

    let edge: DeckBarEdge
    let leading: [DeckBarItem]
    let trailing: [DeckBarItem]
    let more: [DeckAction]
}

func deckBarItems(for context: DeckContext) -> DeckBar {
    let offered = DeckAction.allCases.filter { $0 != .signIn || context.offersSignIn }
    let isRoomy = context.width >= DeckBar.roomyWidth
    let leadingActions: [DeckAction] = isRoomy ? [.inputSwitch, .zoom, .inputCheck] : [.inputSwitch, .zoom]
    let trailingActions: [DeckAction] = (isRoomy ? [.connectionCheck, .signIn] : []) + [.displayFocus, .hideDeck]
    func bar(keeping kept: [DeckAction]) -> DeckBar {
        DeckBar(
            edge: context.pose == .tabletop ? .belowInput : .aboveInput,
            leading: [.shortcutSlot] + leadingActions.filter(kept.contains).map(DeckBarItem.action),
            trailing: trailingActions.filter(kept.contains).map(DeckBarItem.action) + [.more],
            more: offered.filter { !kept.contains($0) }
        )
    }
    let preferred = (leadingActions + trailingActions).filter(offered.contains)
    let kept = DeckBar.overflowOrder.reduce(preferred) { kept, action in
        DeckMetrics.minimumWidth(of: bar(keeping: kept), barHeight: DeckMetrics.barHeight) > context.width
            ? kept.filter { $0 != action }
            : kept
    }
    return bar(keeping: kept)
}
