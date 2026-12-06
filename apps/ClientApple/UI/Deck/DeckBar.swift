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

    let edge: DeckBarEdge
    let leading: [DeckBarItem]
    let trailing: [DeckBarItem]
    let more: [DeckAction]
}

func deckBarItems(for context: DeckContext) -> DeckBar {
    let offered = DeckAction.allCases.filter { $0 != .signIn || context.offersSignIn }
    let isRoomy = context.width >= DeckBar.roomyWidth
    let leadingActions: [DeckAction] = isRoomy ? [.inputSwitch, .zoom, .inputCheck] : [.inputSwitch, .zoom]
    let roomyTrailing: [DeckAction] = isRoomy ? [.connectionCheck, .signIn] : []
    let trailingActions = roomyTrailing.filter(offered.contains) + [.displayFocus]
    let inBar = leadingActions + trailingActions
    return DeckBar(
        edge: context.pose == .tabletop ? .belowInput : .aboveInput,
        leading: [.shortcutSlot] + leadingActions.map(DeckBarItem.action),
        trailing: trailingActions.map(DeckBarItem.action) + [.more],
        more: offered.filter { !inBar.contains($0) }
    )
}
