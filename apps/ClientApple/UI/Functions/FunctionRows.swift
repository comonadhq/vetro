import SwiftUI

private let palette = KitPalette.standard

extension View {
    func home(_ function: VetroFunction) -> some View {
        modifier(FunctionHome(
            function: function,
            shape: AnyShape(.rect(cornerRadius: KitRadius.tile)),
            tint: KitTint.blue.color
        ))
    }

    @ViewBuilder
    func home(of function: VetroFunction?, shape: some Shape, tint: Color) -> some View {
        if let function {
            modifier(FunctionHome(function: function, shape: AnyShape(shape), tint: tint))
        } else {
            self
        }
    }

    func scrollsToShownFunction() -> some View {
        modifier(ShownFunctionScroll())
    }

    func showingFunctions(of store: WorkspaceStore) -> some View {
        modifier(ShownFunctionEnd(store: store))
    }
}

struct FunctionMarkTimes {
    var speech = Duration.milliseconds(700)
    var mark = Duration.seconds(1)
    var longest = Duration.seconds(4)
}

extension EnvironmentValues {
    @Entry var functionMarkTimes = FunctionMarkTimes()
}

private struct ShownFunctionEnd: ViewModifier {
    let store: WorkspaceStore

    @Environment(\.functionMarkTimes) private var times

    func body(content: Content) -> some View {
        content
            .environment(store)
            .task(id: store.shownFunction) {
                if let function = store.shownFunction {
                    try? await Task.sleep(for: times.longest)
                    store.endShowing(function)
                }
            }
    }
}

private struct FunctionHome: ViewModifier {
    let function: VetroFunction
    let shape: AnyShape
    let tint: Color

    @Environment(WorkspaceStore.self) private var store: WorkspaceStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.functionMarkTimes) private var times
    @AccessibilityFocusState private var hasVoiceOver: Bool
    @State private var isMarked = false

    func body(content: Content) -> some View {
        content
            .overlay {
                shape
                    .fill(tint.opacity(isMarked ? 0.18 : 0))
                    .allowsHitTesting(false)
            }
            .accessibilityFocused($hasVoiceOver)
            .id(function.id)
            .task(id: store?.shownFunction) {
                guard let store, store.shownFunction == function else {
                    return
                }
                mark(true)
                try? await Task.sleep(for: times.speech)
                hasVoiceOver = !Task.isCancelled
                try? await Task.sleep(for: times.mark)
                mark(false)
                store.endShowing(function)
            }
    }

    private func mark(_ isOn: Bool) {
        withAnimation(KitMotion.settle.animation(reduceMotion: reduceMotion)) {
            isMarked = isOn
        }
    }
}

private struct ShownFunctionScroll: ViewModifier {
    @Environment(WorkspaceStore.self) private var store: WorkspaceStore?

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.task(id: store?.shownFunction) {
                if let function = store?.shownFunction {
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo(function.id, anchor: .top)
                }
            }
        }
    }
}

struct FunctionRow: View {
    let function: VetroFunction
    let value: LocalizedStringResource?
    let block: FunctionBlock?
    let opensPage: Bool
    let action: () -> Void

    init(
        _ function: VetroFunction,
        value: LocalizedStringResource? = nil,
        block: FunctionBlock? = nil,
        opensPage: Bool = true,
        action: @escaping () -> Void
    ) {
        self.function = function
        self.value = value
        self.block = block
        self.opensPage = opensPage
        self.action = action
    }

    var body: some View {
        BlockableRow(
            function: function,
            line: function.line(blockedBy: block),
            isBlocked: block != nil,
            action: action
        ) {
            HStack(spacing: 8) {
                if let value {
                    Text(value)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                }
                if opensPage {
                    KitChevron()
                }
            }
        }
        .home(function)
    }
}

struct FunctionResultRow: View {
    let result: FunctionResult
    var isOn = false
    var opensPage = true
    var hint: LocalizedStringResource?
    let open: (FunctionHit) -> Void

    var body: some View {
        Group {
            if result.hits.count > 1, result.block == nil {
                Menu {
                    Section("Which Mac?") {
                        ForEach(result.hits) { hit in
                            Button { open(hit) } label: {
                                Text(verbatim: hit.shownMacName ?? "")
                                if let block = hit.block {
                                    Text(verbatim: block.text)
                                }
                            }
                            .disabled(hit.block != nil)
                        }
                    }
                } label: {
                    KitRow(glyph: result.function.glyph, title: result.function.title, verbatimSubtitle: line) {
                        KitMenuChevron()
                    }
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            } else {
                BlockableRow(
                    function: result.function,
                    line: line,
                    isBlocked: result.block != nil,
                    action: { result.hits.first.map(open) },
                    trailing: { trailing }
                )
            }
        }
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityHint(hint.map { Text($0) } ?? Text(verbatim: ""))
        .accessibilityIdentifier("function.hit.\(result.id)")
    }

    private var line: String {
        result.line
    }

    @ViewBuilder private var trailing: some View {
        if isOn {
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .accessibilityHidden(true)
        } else if opensPage, result.block == nil {
            KitChevron()
        }
    }
}

struct BlockableRow<Trailing: View>: View {
    let function: VetroFunction
    let line: String
    let isBlocked: Bool
    let action: () -> Void
    @ViewBuilder let trailing: Trailing

    var body: some View {
        let row = KitRow(
            glyph: function.glyph,
            title: function.title,
            verbatimSubtitle: line,
            action: isBlocked ? nil : action
        ) {
            trailing
        }
        if isBlocked {
            row
                .environment(\.isKitRowDimmed, true)
                .accessibilityRepresentation {
                    Button {} label: { Text(verbatim: "\(String(localized: function.title)), \(line)") }
                        .disabled(true)
                }
        } else {
            row
        }
    }
}

struct FunctionSwitch: View {
    let function: VetroFunction
    let block: FunctionBlock?
    @Binding var isOn: Bool

    init(_ function: VetroFunction, block: FunctionBlock? = nil, isOn: Binding<Bool>) {
        self.function = function
        self.block = block
        _isOn = isOn
    }

    var body: some View {
        KitRow(
            glyph: function.glyph,
            title: function.title,
            verbatimSubtitle: function.line(blockedBy: block)
        ) {
            control
        }
        .environment(\.isKitRowDimmed, block != nil)
        .accessibilityRepresentation {
            control.accessibilityHint(Text(verbatim: function.line(blockedBy: block)))
        }
        .home(function)
    }

    private var control: some View {
        Toggle(isOn: $isOn) { Text(function.title) }
            .labelsHidden()
            .disabled(block != nil && !isOn)
            .accessibilityIdentifier("function.\(function.id)")
    }
}

private extension WorkspaceStore {
    func endShowing(_ function: VetroFunction) {
        if shownFunction == function {
            shownFunction = nil
        }
    }
}

extension VetroFunction {
    func line(blockedBy block: FunctionBlock?) -> String {
        block?.text ?? String(localized: sentence)
    }
}
