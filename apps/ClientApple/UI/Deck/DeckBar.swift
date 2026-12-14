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
    case dictation
    case displayFocus
    case hideDeck
    case inputCheck
    case connectionCheck
    case signIn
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
        .signIn, .connectionCheck, .inputCheck, .dictation, .hideDeck, .displayFocus, .inputSwitch, .zoom
    ]

    let edge: DeckBarEdge
    let leading: [DeckBarItem]
    let center: [DeckBarItem]
    let trailing: [DeckBarItem]
    let more: [DeckAction]
}

func deckBarItems(for context: DeckContext) -> DeckBar {
    let offered = DeckAction.allCases.filter { $0 != .signIn || context.offersSignIn }
    let isRoomy = context.width >= DeckBar.roomyWidth
    let leadingActions: [DeckAction] = isRoomy ? [.inputSwitch, .zoom, .inputCheck] : [.inputSwitch, .zoom]
    let centerActions: [DeckAction] = [.dictation]
    let trailingActions: [DeckAction] = (isRoomy ? [.connectionCheck, .signIn] : []) + [.displayFocus, .hideDeck]
    func bar(keeping kept: [DeckAction]) -> DeckBar {
        DeckBar(
            edge: context.pose == .tabletop ? .belowInput : .aboveInput,
            leading: [.shortcutSlot] + leadingActions.filter(kept.contains).map(DeckBarItem.action),
            center: centerActions.filter(kept.contains).map(DeckBarItem.action),
            trailing: trailingActions.filter(kept.contains).map(DeckBarItem.action) + [.more],
            more: offered.filter { !kept.contains($0) }
        )
    }
    let preferred = (leadingActions + centerActions + trailingActions).filter(offered.contains)
    let kept = DeckBar.overflowOrder.reduce(preferred) { kept, action in
        DeckMetrics.minimumWidth(of: bar(keeping: kept), barHeight: DeckMetrics.barHeight) > context.width
            ? kept.filter { $0 != action }
            : kept
    }
    return bar(keeping: kept)
}

enum WorkspaceMacMenuItem: Equatable, Hashable, Sendable {
    case macResources
    case macUpdate
    case lockMac
    case sleepMac
    case clearCaches
    case removeApp

    static func items(
        canControlHostPower: Bool,
        canControlHostCare: Bool,
        supportsHostRemoteUpdate: Bool = false
    ) -> [Self] {
        var result: [Self] = [.macResources]
        if supportsHostRemoteUpdate {
            result.append(.macUpdate)
        }
        if canControlHostPower {
            result.append(contentsOf: [.lockMac, .sleepMac])
        }
        if canControlHostCare {
            result.append(contentsOf: [.clearCaches, .removeApp])
        }
        return result
    }
}

enum WorkspaceMoreMenuMode: Equatable, Sendable {
    case split
    case fullScreen
}

enum WorkspaceMoreQuickTool: Equatable, Hashable, Sendable {
    case audio
    case shortcutBar
    case dictation
    case sendClipboard
    case clipboardSync
    case fileTransfer
}

enum WorkspaceMoreDiagnosticsItem: Equatable, Hashable, Sendable {
    case touchGestures
    case customizeToolbar
    case inputCheck
    case connectionCheck
    case signIn
}

struct WorkspaceMoreMenuContext: Equatable, Sendable {
    let mode: WorkspaceMoreMenuMode
    let overflowActions: [DeckAction]
    let hasFileImporter: Bool
    let fileTransferMode: ClientFileTransferMenuMode
    let canControlHostPower: Bool
    let canControlHostCare: Bool
    let supportsHostRemoteUpdate: Bool

    init(
        mode: WorkspaceMoreMenuMode,
        overflowActions: [DeckAction],
        hasFileImporter: Bool,
        fileTransferMode: ClientFileTransferMenuMode,
        canControlHostPower: Bool,
        canControlHostCare: Bool,
        supportsHostRemoteUpdate: Bool = false
    ) {
        self.mode = mode
        self.overflowActions = overflowActions
        self.hasFileImporter = hasFileImporter
        self.fileTransferMode = fileTransferMode
        self.canControlHostPower = canControlHostPower
        self.canControlHostCare = canControlHostCare
        self.supportsHostRemoteUpdate = supportsHostRemoteUpdate
    }
}

struct WorkspaceMoreMenuLayout: Equatable, Sendable {
    let overflowBarActions: [DeckAction]
    let quickTools: [WorkspaceMoreQuickTool]
    let macItems: [WorkspaceMacMenuItem]
    let diagnosticsItems: [WorkspaceMoreDiagnosticsItem]

    var topLevelRowCount: Int {
        overflowBarActions.count
            + quickTools.count
            + (macItems.isEmpty ? 0 : 1)
            + (diagnosticsItems.isEmpty ? 0 : 1)
    }

    static func build(for context: WorkspaceMoreMenuContext) -> Self {
        let diagnosticActions: Set<DeckAction> = [.inputCheck, .connectionCheck, .signIn]
        let overflowBarActions = context.overflowActions.filter { !diagnosticActions.contains($0) }

        var quickTools: [WorkspaceMoreQuickTool] = [.audio]
        switch context.mode {
        case .split:
            quickTools.append(.shortcutBar)
        case .fullScreen:
            if !overflowBarActions.contains(.dictation) {
                quickTools.append(.dictation)
            }
        }
        quickTools.append(contentsOf: [.sendClipboard, .clipboardSync])
        if context.fileTransferMode != .send || context.hasFileImporter {
            quickTools.append(.fileTransfer)
        }

        let macItems: [WorkspaceMacMenuItem] = switch context.mode {
        case .split:
            []
        case .fullScreen:
            WorkspaceMacMenuItem.items(
                canControlHostPower: context.canControlHostPower,
                canControlHostCare: context.canControlHostCare,
                supportsHostRemoteUpdate: context.supportsHostRemoteUpdate
            )
        }

        var diagnosticsItems: [WorkspaceMoreDiagnosticsItem] = [.touchGestures, .customizeToolbar]
        if context.overflowActions.contains(.inputCheck) {
            diagnosticsItems.append(.inputCheck)
        }
        if context.overflowActions.contains(.connectionCheck) {
            diagnosticsItems.append(.connectionCheck)
        }
        if context.overflowActions.contains(.signIn) {
            diagnosticsItems.append(.signIn)
        }

        return Self(
            overflowBarActions: overflowBarActions,
            quickTools: quickTools,
            macItems: macItems,
            diagnosticsItems: diagnosticsItems
        )
    }
}
