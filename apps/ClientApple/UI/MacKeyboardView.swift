import CoreProtocol
import SwiftUI

struct MacKeyboardKeyFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

extension EnvironmentValues {
    @Entry var keyboardPreviewLayer: MacKeyboardView.Layer?
}

struct MacKeyboardView: View {
    let store: WorkspaceStore
    let placement: KeyboardPlacement
    var isFloating = false
    @State private var touches: KeyboardTouchController
    @Environment(\.keyboardPreviewLayer) private var previewLayer
    private let coveredByControls: Bool

    init(
        store: WorkspaceStore,
        placement: KeyboardPlacement,
        isFloating: Bool = false,
        coveredByControls: Bool = false
    ) {
        self.store = store
        self.placement = placement
        self.isFloating = isFloating
        self.coveredByControls = coveredByControls
        _touches = State(initialValue: KeyboardTouchController(
            store: store,
            feedback: SystemKeyFeedbackPlayer.shared
        ))
    }

    nonisolated static func accessibilityLabel(
        tapName: LocalizedStringResource,
        holdAction: ToolbarHoldAction
    ) -> LocalizedStringResource {
        guard let holdPhrase = holdAction.spokenHoldPhrase else {
            return tapName
        }
        return "\(tapName). \(holdPhrase)"
    }

    nonisolated static func accessibilityTraits(of role: Role, isActive: Bool) -> AccessibilityTraits {
        if case .dictationLanguage = role {
            return .isButton
        }
        return isActive ? [.isButton, .isSelected] : .isButton
    }

    var body: some View {
        let layer = previewLayer ?? touches.engine.layer
        let plan = touches.plan(for: placement, layer: layer)
        ZStack(alignment: .topLeading) {
            if !isFloating {
                ForEach(plan.panels, id: \.minX) { panel in
                    DeckPalette.keyboardPanel.color
                        .frame(width: panel.width, height: panel.height)
                        .offset(x: panel.minX, y: panel.minY)
                }
                DeckPalette.keyboardPanel.color
                    .frame(width: placement.frame.width, height: placement.bottomInset)
                    .offset(y: placement.frame.height - placement.bottomInset)
            }
            KeyboardTouchView(controller: touches, placement: placement)
            ForEach(plan.keys) { placed in
                homedKeyView(placed.key, size: placed.frame.size, layer: layer)
                    .offset(x: placed.frame.minX, y: placed.frame.minY)
            }
            .allowsHitTesting(false)
        }
        .frame(width: placement.frame.width, height: placement.frame.height, alignment: .topLeading)
        .preference(
            key: MacKeyboardKeyFramesKey.self,
            value: Dictionary(uniqueKeysWithValues: plan.keys.map { ($0.id, $0.frame) })
        )
        .onDisappear {
            touches.cancelAll()
        }
        .onChange(of: canType) { _, canType in
            if !canType {
                touches.cancelAll()
            }
        }
        .onChange(of: store.toolbarConfiguration) {
            touches.cancelAll()
        }
        .onChange(of: placement.arrangement) {
            touches.cancelAll()
        }
    }

    private var canType: Bool {
        store.isEffectiveInputEnabled && store.isWorkspaceFocused && store.readyInputSurfaceRevision != nil
    }

    @ViewBuilder
    private func homedKeyView(_ key: Key, size: CGSize, layer: Layer) -> some View {
        if key.role == .dictation {
            keyView(key, size: size, layer: layer).home(.dictation)
        } else {
            keyView(key, size: size, layer: layer)
        }
    }

    @ViewBuilder
    private func keyView(_ key: Key, size: CGSize, layer: Layer) -> some View {
        let holdAction = store.toolbarConfiguration.holdAction(forKeyID: key.id)
        let isActive = isActive(key.role, layer: layer)
        let isClick = key.cap?.scancode == MacKeycodeMap.space && store.isSpaceTheMouseButton
        let face = MacKeyboardKeyFace(role: key.role, isShifted: store.shownKeyModifiers.contains(.shift))
        let cap = MacKeyboardKeyCapView(
            face: isClick ? .click : face,
            size: size,
            isActive: isActive,
            isPressed: touches.engine.pressedKeyIDs.contains(key.id),
            isFloating: isFloating,
            activeTint: key.role == .dictation && store.dictationState.isMicrophoneOpen ? .red : .blue
        )
        if coveredByControls {
            cap.accessibilityHidden(true)
        } else {
            cap
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(Self.accessibilityTraits(of: key.role, isActive: isActive))
                .accessibilityLabel(Text(Self.accessibilityLabel(
                    tapName: key.role == .dictation && isActive ? "Stop Dictation" : face.spokenName,
                    holdAction: holdAction
                )))
                .accessibilityHint(hint(for: key.role).map { Text($0) } ?? Text(""))
                .accessibilityAction {
                    touches.activate(key)
                }
                .accessibilityActions {
                    if holdAction != .none {
                        Button {
                            performAccessibleHold(holdAction)
                        } label: {
                            Text(holdAction.accessibilityActionTitle)
                        }
                    }
                }
                .accessibilityIdentifier("workspace.key.\(key.id)")
                .accessibilityValue(value(for: key.role).map { Text(verbatim: $0) } ?? Text(""))
                .disabled(!canUse(key.role) && !isActive)
        }
    }

    private func isActive(_ role: Role, layer: Layer) -> Bool {
        switch role {
        case let .modifier(modifier): store.shownKeyModifiers.contains(modifier)
        case .dictation, .dictationLanguage: store.isDictationActive
        case .function: layer == .function
        case .type, .system: false
        }
    }

    private func hint(for role: Role) -> LocalizedStringResource? {
        switch role {
        case .type, .modifier, .system:
            WorkspaceAccessibilityCopy.remoteInputHint(
                isInputEnabled: store.isEffectiveInputEnabled,
                block: store.inputBlockReason
            )
        case .dictation:
            WorkspaceAccessibilityCopy.dictationHint(
                isInputEnabled: store.isEffectiveInputEnabled,
                block: store.inputBlockReason,
                isActive: store.isDictationActive
            )
        case .dictationLanguage:
            store.dictationLanguages.next.map { "Switches to \(DictationLanguages.title(of: $0))" }
        case .function:
            nil
        }
    }

    private func value(for role: Role) -> String? {
        guard case .dictationLanguage = role else {
            return nil
        }
        return store.dictationLanguages.active.map { DictationLanguages.title(of: $0) }
    }

    private func canUse(_ role: Role) -> Bool {
        switch role {
        case .dictation, .dictationLanguage: store.isEffectiveInputEnabled
        case .type, .modifier, .system, .function: true
        }
    }

    private func performAccessibleHold(_ holdAction: ToolbarHoldAction) {
        store.showInputBlockNotice()
        if case let .modifier(modifier) = holdAction {
            store.toggleOnScreenModifier(modifier.keyModifier)
        } else {
            store.hold(holdAction)
        }
    }
}
