import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct MacKeyboardKeyFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

struct MacKeyboardView: View {
    static let coordinateSpaceName = "MacKeyboardView"
    static let functionRowStorageKey = "workspace.keyboard.functionRow"

    let store: WorkspaceStore
    @State private var page: Page = .letters
    @AppStorage(MacKeyboardView.functionRowStorageKey) private var functionRow: FunctionRow = .systemActions
    @State private var holdEngine = ToolbarKeyHoldEngine()
    @State private var holdTasks: [String: Task<Void, Never>] = [:]
    @State private var pressedHoldKeyIDs: Set<String> = []

    nonisolated static func accessibilityLabel(tapName: String, holdAction: ToolbarHoldAction) -> String {
        guard let holdPhrase = holdAction.spokenHoldPhrase else {
            return tapName
        }
        return "\(tapName). \(holdPhrase)"
    }

    var body: some View {
        GeometryReader { proxy in
            let metrics = KeyboardMetrics(size: proxy.size)
            let rows = Self.layout(
                page: page,
                functionRow: functionRow,
                width: metrics.widthClass,
                toolbar: store.toolbarConfiguration
            )
            let panel = RoundedRectangle(cornerRadius: DeckMetrics.panelRadius, style: .continuous)
            Group {
                if metrics.needsVerticalScroll {
                    ScrollView(.vertical, showsIndicators: false) {
                        keyboardRows(rows, metrics: metrics)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .background(DeckPalette.keyboardPanel.color, in: panel)
                    .clipShape(panel)
                } else {
                    keyboardRows(rows, metrics: metrics)
                        .background(DeckPalette.keyboardPanel.color, in: panel)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .coordinateSpace(name: Self.coordinateSpaceName)
        }
        .onDisappear {
            cancelAllActiveHolds()
        }
        .onChange(of: store.isEffectiveInputEnabled) { _, enabled in
            if !enabled {
                cancelAllActiveHolds()
            }
        }
        .onChange(of: store.isWorkspaceFocused) { _, focused in
            if !focused {
                cancelAllActiveHolds()
            }
        }
        .onChange(of: store.readyInputSurfaceRevision) { _, revision in
            if revision == nil {
                cancelAllActiveHolds()
            }
        }
        .onChange(of: store.toolbarConfiguration) { _, _ in
            cancelAllActiveHolds()
        }
    }

    private func keyboardRows(_ rows: [Row], metrics: KeyboardMetrics) -> some View {
        VStack(spacing: metrics.rowSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                keyRow(row, metrics: metrics, height: index == 0 ? metrics.functionRowHeight : metrics.keyHeight)
            }
        }
        .padding(metrics.padding)
    }

    private func keyRow(_ row: Row, metrics: KeyboardMetrics, height: CGFloat) -> some View {
        HStack(spacing: metrics.keySpacing) {
            ForEach(Array(zip(row.keys, metrics.widths(for: row))), id: \.0.id) { key, width in
                keyButton(key, widthClass: metrics.widthClass, width: width, height: height)
            }
        }
        .frame(width: metrics.keyboardWidth)
    }

    @ViewBuilder
    private func keyButton(_ key: Key, widthClass: WidthClass, width: CGFloat, height: CGFloat) -> some View {
        let face = MacKeyboardKeyFace(role: key.role)
        let active = isActive(key.role)
        let holdAction = store.toolbarConfiguration.holdAction(forKeyID: key.id)
        let spokenLabel = Self.accessibilityLabel(tapName: face.spokenName, holdAction: holdAction)
        if holdAction == .none {
            Button {
                press(key.role, widthClass: widthClass)
            } label: {
                MacKeyboardKeyCapLabel(face: face, width: width, height: height)
            }
            .buttonStyle(MacKeyboardKeyCapButtonStyle(isSpecial: face.isSpecial, isActive: active))
            .background(keyFrameReporter(for: face.frameName))
            .accessibilityLabel(spokenLabel)
            .accessibilityValue(accessibilityValue(for: key.role))
            .accessibilityAddTraits(active ? .isSelected : [])
        } else {
            let isPressed = pressedHoldKeyIDs.contains(key.id)
            MacKeyboardKeyCapLabel(face: face, width: width, height: height)
                .foregroundStyle(active ? Color.white : palette.textPrimary.color)
                .background(
                    MacKeyboardKeyCapButtonStyle.fill(
                        isSpecial: face.isSpecial,
                        isActive: active,
                        isPressed: isPressed
                    ),
                    in: .rect(cornerRadius: 7, style: .continuous)
                )
                .shadow(color: DeckPalette.keyShadow.color, radius: 0, x: 0, y: 1)
                .background(keyFrameReporter(for: face.frameName))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if pressedHoldKeyIDs.insert(key.id).inserted {
                                handleHoldTouchDown(keyID: key.id, holdAction: holdAction)
                            }
                        }
                        .onEnded { value in
                            pressedHoldKeyIDs.remove(key.id)
                            let hitBounds = CGRect(origin: .zero, size: CGSize(width: width, height: height))
                                .insetBy(dx: -12, dy: -12)
                            handleHoldTouchUp(
                                keyID: key.id,
                                role: key.role,
                                widthClass: widthClass,
                                insideBounds: hitBounds.contains(value.location)
                            )
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
                .accessibilityLabel(spokenLabel)
                .accessibilityValue(accessibilityValue(for: key.role))
                .accessibilityAction {
                    press(key.role, widthClass: widthClass)
                }
                .accessibilityAction(named: Text(holdAction.accessibilityActionTitle)) {
                    performAccessibleHold(holdAction)
                }
        }
    }

    private func accessibilityValue(for role: Role) -> String {
        role == .functionRowToggle ? functionRow.accessibilityTitle : ""
    }

    private func isActive(_ role: Role) -> Bool {
        switch role {
        case let .modifier(key):
            store.keyboardForwarder.effectiveOnScreenModifiers.contains(key.modifier)
        case .functionRowToggle:
            functionRow != .systemActions
        case .type, .system, .page:
            false
        }
    }

    private func handleHoldTouchDown(keyID: String, holdAction: ToolbarHoldAction) {
        holdTasks[keyID]?.cancel()
        let start = Date.timeIntervalSinceReferenceDate
        _ = holdEngine.touchDown(keyID: keyID, holdAction: holdAction, at: start)
        holdTasks[keyID] = Task { @MainActor in
            try? await Task.sleep(for: .seconds(ToolbarKeyHoldEngine.holdThresholdSeconds))
            guard !Task.isCancelled else {
                return
            }
            let effect = holdEngine.evaluateHold(
                for: keyID,
                at: start + ToolbarKeyHoldEngine.holdThresholdSeconds
            )
            await applyHoldEffect(effect)
        }
    }

    private func handleHoldTouchUp(keyID: String, role: Role, widthClass: WidthClass, insideBounds: Bool) {
        holdTasks[keyID]?.cancel()
        holdTasks.removeValue(forKey: keyID)
        let effect = holdEngine.touchUp(keyID: keyID, insideBounds: insideBounds)
        if effect == .performTap {
            press(role, widthClass: widthClass)
            return
        }
        Task { @MainActor in
            await applyHoldEffect(effect)
        }
    }

    private func applyHoldEffect(_ effect: ToolbarKeyHoldEffect) async {
        switch effect {
        case .none, .performTap:
            break
        case let .beginHeldModifier(modifier):
            await store.beginHeldOnScreenModifier(modifier)
        case let .endHeldModifier(modifier):
            await store.endHeldOnScreenModifier(modifier)
        case let .triggerSystemAction(action):
            await store.triggerToolbarHoldAction(.systemAction(action))
        case let .triggerShortcut(preset):
            await store.triggerToolbarHoldAction(.shortcut(preset))
        }
    }

    private func performAccessibleHold(_ holdAction: ToolbarHoldAction) {
        switch holdAction {
        case .none:
            break
        case let .modifier(modifier):
            store.toggleOnScreenModifier(modifier.keyModifier)
        case .systemAction, .shortcut:
            Task { await store.triggerToolbarHoldAction(holdAction) }
        }
    }

    private func cancelAllActiveHolds() {
        for task in holdTasks.values {
            task.cancel()
        }
        holdTasks.removeAll()
        pressedHoldKeyIDs.removeAll()
        let releasedModifiers = holdEngine.cancelAll()
        for modifier in releasedModifiers {
            Task { @MainActor in
                await store.endHeldOnScreenModifier(modifier)
            }
        }
    }

    private func press(_ role: Role, widthClass: WidthClass) {
        switch role {
        case let .type(cap):
            Task { await store.tapOnScreenKey(scancode: cap.scancode, extraModifiers: cap.extraModifiers) }
        case let .modifier(key):
            store.toggleOnScreenModifier(key.modifier)
        case let .system(action):
            Task { await store.triggerSystemAction(action) }
        case let .page(target):
            page = target
            store.keyboardForwarder.limitOnScreenModifiers(
                to: Self.shownModifiers(
                    page: target,
                    functionRow: functionRow,
                    width: widthClass,
                    toolbar: store.toolbarConfiguration
                )
            )
        case .functionRowToggle:
            functionRow = functionRow.toggled
        }
    }

    private func keyFrameReporter(for name: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: MacKeyboardKeyFramesKey.self,
                value: [name: proxy.frame(in: .named(Self.coordinateSpaceName))]
            )
        }
    }
}

private struct KeyboardMetrics {
    private static let minimumKeyHeight: CGFloat = 24
    private static let functionRowScale: CGFloat = 0.8

    let widthClass: MacKeyboardView.WidthClass
    let padding: CGFloat
    let rowSpacing: CGFloat
    let keySpacing: CGFloat
    let unit: CGFloat
    let keyboardWidth: CGFloat
    let keyHeight: CGFloat
    let functionRowHeight: CGFloat
    let needsVerticalScroll: Bool

    init(size: CGSize) {
        let width = size.width > 0 ? size.width : 320
        let height = size.height > 0 ? size.height : 320
        widthClass = MacKeyboardView.WidthClass(width: width)
        let isWide = widthClass == .wide
        switch widthClass {
        case .narrow:
            padding = 3
            rowSpacing = 4
            keySpacing = 2
        case .compact:
            padding = 4
            rowSpacing = 6
            keySpacing = 4
        case .wide:
            padding = 10
            rowSpacing = 8
            keySpacing = 6
        }
        let innerWidth = max(1, width - padding * 2)
        let rows = MacKeyboardView.layout(page: .letters, functionRow: .systemActions, width: widthClass)
        let unitRows = rows.filter { $0.sizing == .units }
        let spacing = keySpacing
        let fittedUnit = unitRows
            .map { (innerWidth - Self.gaps(in: $0, spacing: spacing)) / Self.span(of: $0) }
            .min() ?? innerWidth / 10
        let resolvedUnit = min(isWide ? 64 : 48, fittedUnit)
        unit = resolvedUnit
        keyboardWidth = min(
            innerWidth,
            unitRows.map { Self.span(of: $0) * resolvedUnit + Self.gaps(in: $0, spacing: spacing) }.max() ?? innerWidth
        )
        let available = height - padding * 2 - rowSpacing * CGFloat(rows.count - 1)
        let fittedHeight = floor(available / (CGFloat(rows.count - 1) + Self.functionRowScale))
        keyHeight = min(isWide ? 56 : 46, max(Self.minimumKeyHeight, fittedHeight))
        functionRowHeight = floor(keyHeight * Self.functionRowScale)
        needsVerticalScroll = fittedHeight < Self.minimumKeyHeight
    }

    func widths(for row: MacKeyboardView.Row) -> [CGFloat] {
        switch row.sizing {
        case .units:
            return row.keys.map { $0.span * unit }
        case .weights:
            let free = keyboardWidth - Self.gaps(in: row, spacing: keySpacing)
            let total = Self.span(of: row)
            return row.keys.map { free * $0.span / total }
        }
    }

    private static func span(of row: MacKeyboardView.Row) -> CGFloat {
        row.keys.reduce(0) { $0 + $1.span }
    }

    private static func gaps(in row: MacKeyboardView.Row, spacing: CGFloat) -> CGFloat {
        spacing * CGFloat(max(0, row.keys.count - 1))
    }
}
