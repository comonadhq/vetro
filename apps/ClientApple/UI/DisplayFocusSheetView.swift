import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct DisplayFocusSheetView: View {
    let store: WorkspaceStore
    let displays: [DisplayDescriptor]
    let onOpenMacUpdate: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var vetroDisplayBinding: Binding<Bool> {
        Binding(
            get: { store.isVetroDisplayOn },
            set: { isOn in
                Task { await store.setVetroDisplay(isOn: isOn) }
            }
        )
    }

    private var onlyThisDisplayBinding: Binding<Bool> {
        Binding(
            get: { store.isOnlyThisDisplayOn },
            set: { isOn in
                Task { await store.setOnlyThisDisplay(isOn: isOn) }
            }
        )
    }

    private var blackScreensBinding: Binding<Bool> {
        Binding(
            get: { store.isBlackScreensOn },
            set: { isOn in
                Task { await store.setBlackScreens(isOn: isOn) }
            }
        )
    }

    var body: some View {
        KitSheet(title: "Windows", onClose: { dismiss() }, content: {
            ScrollViewReader { page in
                KitScrollPage {
                    ToolHintCard(store: store, tool: .windows)
                    WindowPicturesCard(store: store, displays: displays, onOpenMacUpdate: onOpenMacUpdate)
                        .home(.arrangeWindows)
                    WindowListSection(store: store)
                    followSection
                    displaysSection
                    virtualDisplaySection
                }
                .onChange(of: store.windows.problem) { _, problem in
                    if problem != nil {
                        withAnimation { page.scrollTo(WindowsNoticeRow.scrollID, anchor: .center) }
                    }
                }
            }
        })
        .onAppear(perform: store.loadWindows)
        .onChange(of: store.displayFocusState.activeOutcome?.surfaceRevision) {
            store.loadWindows()
        }
        .onChange(of: store.reportedWindowBlock) {
            store.reportedWindowBlockChanged()
        }
        .onChange(of: store.firstScreen.wanted?.window) { _, wanted in
            if wanted == nil {
                store.loadWindows()
            }
        }
        .onDisappear(perform: store.closeWindows)
    }

    private var isRequestPending: Bool {
        store.displayFocusState.pendingRequestID != nil || store.windows.arranging != nil
    }

    private var virtualDisplaySection: some View {
        let sizeBlock = store.block(of: .textSize)
        return KitCard {
            FunctionSwitch(.vetroDisplay, block: store.block(of: .vetroDisplay), isOn: vetroDisplayBinding)
                .disabled(isRequestPending)
            MacTextSizePicker(selection: store.deviceDisplay.choice.textSize, block: sizeBlock) { size in
                Task { await store.chooseMacTextSize(size) }
            }
            .disabled(sizeBlock != nil || isRequestPending)
            if store.offersOnlyThisDisplay {
                FunctionSwitch(
                    .onlyThisDisplay,
                    block: store.block(of: .onlyThisDisplay),
                    isOn: onlyThisDisplayBinding
                )
                .disabled(isRequestPending)
            }
            if store.offersBlackScreens {
                FunctionSwitch(.blackScreens, block: store.block(of: .blackScreens), isOn: blackScreensBinding)
                    .disabled(store.deviceDisplay.blackScreens.request != nil)
            }
        }
    }

    private var displaysSection: some View {
        KitSection(header: VetroFunction.displays.title, footer: VetroFunction.displays.sentence) {
            if displays.isEmpty {
                screenRecordingRow(orTitle: "The Mac has no display now.")
            } else {
                ForEach(displays, id: \.id) { display in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "display", tint: .blue),
                        verbatimTitle: store.shownName(of: display),
                        verbatimSubtitle: "\(display.width)x\(display.height) @\(display.scaleFactor)x",
                        action: { Task { await store.selectDisplay(display.id) } },
                        trailing: {
                            if store.activeDisplayID == display.id, store.focusedWindowInfo == nil {
                                selectedCheck
                            }
                        }
                    )
                    .disabled(isRequestPending)
                }
            }
        }
        .home(.displays)
    }

    @ViewBuilder
    private func screenRecordingRow(orTitle title: LocalizedStringResource) -> some View {
        if let block = store.inputBlockReason, block == .screenRecordingMissing {
            KitRow(title: block.title, subtitle: store.nextStep(for: block))
        } else {
            KitRow(title: title)
        }
    }

    private var followSection: some View {
        KitCard {
            Group {
                if let board = store.jobBoard, !board.isOver {
                    KitRow(
                        glyph: board.glyph,
                        title: board.headline,
                        verbatimSubtitle: board.detail(on: store.jobs.macName)
                    ) {
                        Button("Stop") {
                            Task { await store.stopFollowing() }
                        }
                        .buttonStyle(.plain)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.textAction.color)
                        .accessibilityLabel(Text("Stop Following"))
                    }
                } else {
                    followRow
                }
            }
            .home(.followWindow)
        }
    }

    private var followRow: some View {
        let function = VetroFunction.followWindow
        let block = store.block(of: function)
        return BlockableRow(
            function: function,
            line: function.line(blockedBy: block),
            isBlocked: block != nil,
            action: {
                dismiss()
                Task { await store.followFrontWindow() }
            },
            trailing: { EmptyView() }
        )
    }

    private var selectedCheck: some View {
        Image(systemName: "checkmark")
            .font(.body.weight(.semibold))
            .foregroundStyle(palette.textAction.color)
            .accessibilityLabel("Selected")
    }
}
