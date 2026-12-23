import CoreGraphics

struct KeyboardPlacement: Equatable, Sendable {
    let arrangement: MacKeyboardView.Arrangement
    let panels: [CGRect]
    var bottomInset: CGFloat = 0

    var frame: CGRect {
        panels.reduce(.null) { $0.union($1) }
    }
}

struct KeyboardPlan: Equatable, Sendable {
    struct PlacedKey: Equatable, Identifiable, Sendable {
        let key: MacKeyboardView.Key
        let frame: CGRect

        var id: String {
            key.id
        }
    }

    private static let rowGap: CGFloat = 6
    private static let topInset: CGFloat = 2
    private static let tallestRow: CGFloat = 68
    private static let reach: CGFloat = 12

    let panels: [CGRect]
    let keys: [PlacedKey]

    init(placement: KeyboardPlacement, layer: MacKeyboardView.Layer, toolbar: KeyboardToolbarConfiguration) {
        let origin = placement.frame.origin
        let localPanels = placement.panels.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        panels = localPanels
        keys = zip(MacKeyboardView.layout(placement.arrangement, layer: layer, toolbar: toolbar), localPanels)
            .flatMap { section, panel in
                Self.place(section, in: panel, bottomInset: placement.bottomInset)
            }
    }

    func key(at point: CGPoint) -> MacKeyboardView.Key? {
        keys
            .map { (key: $0.key, distance: Self.distance(from: point, to: $0.frame)) }
            .filter { $0.distance <= Self.reach }
            .min { $0.distance < $1.distance }?
            .key
    }

    func isPoint(_ point: CGPoint, on key: MacKeyboardView.Key) -> Bool {
        keys.contains { $0.key == key && Self.distance(from: point, to: $0.frame) <= Self.reach * 2 }
    }

    private static func place(
        _ section: MacKeyboardView.Section,
        in panel: CGRect,
        bottomInset: CGFloat
    ) -> [PlacedKey] {
        let gap: CGFloat = switch panel.width / section.columns {
        case ..<30: 2
        case ..<43: 4
        default: 6
        }
        let unit = (panel.width - gap * (section.columns + 1)) / section.columns
        let height = panel.height - bottomInset - topInset
        let pitch = min(height / CGFloat(section.rows.count), tallestRow)
        let top = panel.minY + topInset + (height - pitch * CGFloat(section.rows.count)) / 2
        return section.rows.enumerated().flatMap { index, row in
            let columns = row.reduce(0) { $0 + $1.span }
            var x = panel.midX - (columns * unit + (columns - 1) * gap) / 2
            return row.map { key in
                let width = key.span * unit + (key.span - 1) * gap
                defer { x += width + gap }
                return PlacedKey(
                    key: key,
                    frame: CGRect(
                        x: x,
                        y: top + pitch * CGFloat(index) + rowGap / 2,
                        width: width,
                        height: pitch - rowGap
                    )
                )
            }
        }
    }

    private static func distance(from point: CGPoint, to frame: CGRect) -> CGFloat {
        hypot(
            max(frame.minX - point.x, 0, point.x - frame.maxX),
            max(frame.minY - point.y, 0, point.y - frame.maxY)
        )
    }
}
