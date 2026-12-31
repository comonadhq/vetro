import SwiftUI

private let palette = KitPalette.standard

enum SpeedCardPlace {
    private static let widest: CGFloat = 420
    private static let edge: CGFloat = 12
    private static let gap: CGFloat = 6
    private static let height: CGFloat = 60
    private static let heightWithSentence: CGFloat = 80

    static func frame(
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        buttonCenter: CGPoint,
        hasSentence: Bool
    ) -> CGRect {
        let area = layout.trackpadFrame ?? layout.videoFrame
        let safeArea = snapshot.safeArea
        let top = layout.trackpadFrame == nil ? max(area.minY, safeArea.top) : area.minY
        let start = max(area.minX, safeArea.leading) + edge
        let end = min(area.maxX, snapshot.containerSize.width - safeArea.trailing) - edge
        let row = CGRect(
            x: start,
            y: top + gap,
            width: end - start,
            height: hasSentence ? heightWithSentence : height
        )
        let reach = FoldGeometryAdapter.toolButtonSize + 2 * edge
        let button = CGRect(x: buttonCenter.x - reach / 2, y: buttonCenter.y - reach / 2, width: reach, height: reach)
        guard button.intersects(row) else {
            return row.narrowed(to: widest)
        }
        let isAtLeft = buttonCenter.x < row.midX
        let left = isAtLeft ? button.maxX : row.minX
        let right = isAtLeft ? row.maxX : button.minX
        return CGRect(x: left, y: row.minY, width: right - left, height: row.height).narrowed(to: widest)
    }
}

private extension CGRect {
    func narrowed(to widest: CGFloat) -> CGRect {
        insetBy(dx: max(0, (width - widest) / 2), dy: 0)
    }
}

struct TrackingSpeedCard: View {
    let store: WorkspaceStore
    let hasSentence: Bool

    static let doneTitle: LocalizedStringResource = "Done"
    static let sentence: LocalizedStringResource = "For Pointer and the trackpad only."

    @AccessibilityFocusState private var isFocused: Bool

    private var step: Binding<Double> {
        Binding(
            get: { Double(store.trackingSpeed.step) },
            set: { move(to: $0) }
        )
    }

    func move(to step: Double) {
        if !store.isPalmOnControls {
            store.setTrackingSpeed(TrackingSpeed(step: Int(step.rounded())))
        }
    }

    func close() {
        if !store.isPalmOnControls {
            store.closeSpeedCard()
        }
    }

    private var steps: ClosedRange<Double> {
        Double(TrackingSpeed.steps.lowerBound) ... Double(TrackingSpeed.steps.upperBound)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                glyph("tortoise.fill")
                Slider(value: step, in: steps, step: 1) {
                    Text("Tracking Speed")
                }
                .accessibilityValue("Level \(store.trackingSpeed.step) of \(TrackingSpeed.steps.count)")
                .accessibilityFocused($isFocused)
                .accessibilityIdentifier("workspace.trackingSpeed")
                glyph("hare.fill")
                Button(action: close) {
                    Text(Self.doneTitle)
                }
                .buttonStyle(.plain)
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
                .accessibilityIdentifier("workspace.trackingSpeed.done")
            }
            if hasSentence {
                Text(Self.sentence)
                    .font(.footnote)
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect(cornerRadius: KitRadius.outer, style: .continuous))
        .glassEffect(
            .regular.tint(palette.barButton.color),
            in: .rect(cornerRadius: KitRadius.outer, style: .continuous)
        )
        .gesture(PalmGuard(store: store))
        .accessibilityElement(children: .contain)
        .onAppear { isFocused = true }
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(palette.textSecondary.color)
            .accessibilityHidden(true)
    }
}
