import SwiftUI

enum MacTile: CaseIterable {
    case sendClipboard, sendPhotos, sendFile
    case lockMac, sleepMac
    case zoom, trackingSpeed, gamepad, pencil, simulatorFingers
    case macResources, freeUpSpace, removeApp
    case macAppUpdate, macDetails, settings

    enum Group: CaseIterable {
        case send, power, controls, manage

        var title: LocalizedStringResource? {
            switch self {
            case .send: "Send to Mac"
            case .power: nil
            case .controls: "Control"
            case .manage: "This Mac"
            }
        }
    }

    var group: Group {
        switch self {
        case .sendClipboard, .sendPhotos, .sendFile: .send
        case .lockMac, .sleepMac: .power
        case .zoom, .trackingSpeed, .gamepad, .pencil, .simulatorFingers: .controls
        case .macResources, .freeUpSpace, .removeApp, .macAppUpdate, .macDetails, .settings: .manage
        }
    }

    var function: VetroFunction? {
        switch self {
        case .sendClipboard: .sendClipboard
        case .sendPhotos: .sendPhotos
        case .sendFile: .sendFile
        case .lockMac: .lockMac
        case .sleepMac: .sleepMac
        case .zoom: .zoom
        case .trackingSpeed: .trackingSpeed
        case .gamepad: .gamepad
        case .pencil: .pencil
        case .simulatorFingers: .simulatorFingers
        case .macResources: .macResources
        case .freeUpSpace: .freeUpSpace
        case .removeApp: .removeApp
        case .macAppUpdate: .macAppUpdate
        case .macDetails, .settings: nil
        }
    }
}

extension WorkspaceStore {
    func macTiles(hasMacDetails: Bool) -> [MacTile] {
        MacTile.allCases.filter { tile in
            switch tile {
            case .sendPhotos: fileTransferMenuMode == .send
            case .gamepad, .pencil, .simulatorFingers: macAction(of: tile) != nil
            case .macDetails: hasMacDetails
            case .sendClipboard, .sendFile, .lockMac, .sleepMac, .zoom, .trackingSpeed, .macResources, .freeUpSpace,
                 .removeApp, .macAppUpdate, .settings:
                true
            }
        }
    }

    func macAction(of tile: MacTile) -> VetroAction? {
        ([sendClipboardAction] + macModes + macToolActions).first { $0.function == tile.function }
    }

    var notedInThisMac: [VetroFunction] {
        let modes = MacMode.allCases.map(\.function)
        let shown = macModes.map(\.function)
        return VetroFunction.thisMac.filter { !modes.contains($0) || shown.contains($0) }
    }
}

struct MacTileGrid: Layout {
    static let spacing: CGFloat = 10

    let minWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? minWidth
        let heights = rows(of: subviews, width: width).map(\.height)
        return CGSize(width: width, height: heights.reduce(0, +) + Self.spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let tileWidth = tileWidth(in: bounds.width, items: subviews.count)
        var top = bounds.minY
        for row in rows(of: subviews, width: bounds.width) {
            for (column, tile) in row.tiles.enumerated() {
                tile.place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (tileWidth + Self.spacing), y: top),
                    proposal: ProposedViewSize(width: tileWidth, height: row.height)
                )
            }
            top += row.height + Self.spacing
        }
    }

    func columns(in width: CGFloat, items: Int) -> Int {
        let available = max(1, Int((width + Self.spacing) / (minWidth + Self.spacing)))
        let lines = max(1, (items + available - 1) / available)
        return max(1, (items + lines - 1) / lines)
    }

    private func tileWidth(in width: CGFloat, items: Int) -> CGFloat {
        let count = CGFloat(columns(in: width, items: items))
        return max(0, (width - Self.spacing * (count - 1)) / count)
    }

    private func rows(of subviews: Subviews, width: CGFloat) -> [(tiles: Subviews.SubSequence, height: CGFloat)] {
        let proposal = ProposedViewSize(width: tileWidth(in: width, items: subviews.count), height: nil)
        let count = columns(in: width, items: subviews.count)
        return stride(from: 0, to: subviews.count, by: count).map { start in
            let tiles = subviews[start ..< min(start + count, subviews.count)]
            return (tiles, tiles.map { $0.sizeThatFits(proposal).height }.max() ?? 0)
        }
    }
}
