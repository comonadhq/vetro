import AppKit
import SwiftUI

private let palette = KitPalette.standard

@MainActor
@Observable
final class DesktopBar {
    enum Layout: Equatable {
        case folded, entry, card

        func size(in area: CGRect, height: CGFloat) -> CGSize {
            let width = min(704, max(1, area.width - 24))
            let maxHeight = max(1, area.height - 24)
            switch self {
            case .folded: return CGSize(width: 52, height: 52)
            case .entry: return CGSize(width: width, height: 64)
            case .card: return CGSize(width: width, height: min(height, 546, maxHeight))
            }
        }

        func frame(in area: CGRect, near anchor: CGPoint?, height: CGFloat = 494) -> CGRect {
            let size = size(in: area, height: height)
            let x = (anchor?.x ?? area.midX) - size.width / 2
            let y = anchor?.y ?? (area.minY + 24)
            return CGRect(
                x: min(max(x, area.minX), area.maxX - size.width),
                y: min(max(y, area.minY), area.maxY - size.height),
                width: size.width,
                height: size.height
            )
        }
    }

    enum Page: Int, Identifiable {
        case voice = 0, appAccess = 2

        var id: Self { self }
    }

    var page: Page?
    var folded = false
    var isVisible = false
    var isKey = false
    var options = false
    var presentingOptions = false
    var focus = 0

    func expand() {
        folded = false
        focus += 1
    }

    func fold() {
        folded = true
        options = false
    }
}

final class DesktopRequestPanel: NSPanel {
    var check: (@MainActor (DesktopHand) -> Void)?
    var allowsKeyFocus: (@MainActor () -> Bool)?
    var takesReturn: (@MainActor (DesktopHand, _ isHeld: Bool) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .keyDown { check?(DesktopHand(event: event)) }
        if event.isPlainReturn, isKeyWindow, !(firstResponder is NSText),
           takesReturn?(DesktopHand(event: event), event.isARepeat) == true { return }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { allowsKeyFocus?() ?? true }
    override var canBecomeMain: Bool { false }
}

private extension NSEvent {
    var isPlainReturn: Bool {
        type == .keyDown && [36, 76].contains(keyCode)
            && modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
    }
}

struct DesktopMark: View {
    var side: CGFloat = 36
    var open: CGFloat = 1
    @Environment(\.vetroOptics) private var optics

    var body: some View {
        VetroMark(open: open, onDark: true)
            .kitAnimation(.settle, value: open)
            .padding(side * 0.2)
            .frame(width: side, height: side)
            .background(KitRGB(hex: 0x0A0A0A).color, in: .circle)
            .overlay(Circle().strokeBorder(.white.opacity(0.24)))
            .contentShape(.circle)
    }
}

struct DesktopCommandBar: View {
    let mac: HostSessionController
    @Bindable var desktop: DesktopAsk
    let editing: FocusState<Bool>.Binding
    let target: String?
    let icon: CGImage?
    var hoveringApproval = false
    var markOpen: CGFloat = 1
    let run: () -> Void
    @Environment(\.vetroOptics) private var optics
    @State private var choosing = false
    @State private var connecting = false

    private var panel: DesktopAskWindow { mac.ask.services.panel }
    private var bar: DesktopBar { panel.bar }
    private var canType: Bool {
        mac.ask.isOn && mac.activeSessionID == nil && desktop.phase == .idle
    }

    var body: some View {
        HStack(spacing: 10) {
            if desktop.isBusy || !desktop.remaining.isEmpty {
                DesktopMark(open: markOpen)
                    .onTapGesture(count: 2) { panel.center() }
                    .help("Double-click to center above the Dock")
                    .accessibilityHidden(true)
            } else {
                Button { panel.fold() } label: { DesktopMark(open: markOpen) }
                    .buttonStyle(.plain)
                    .help("Fold Ask Vetro")
                    .accessibilityLabel("Fold Ask Vetro")
            }
            if canType {
                if !desktop.draft.isRecording {
                    Button { bar.options.toggle() } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 24, height: 30)
                    }
                    .buttonStyle(.plain).help("Examples & Modes")
                    .accessibilityLabel("Examples & Modes")
                    .accessibilityIdentifier("desktopAsk.options")
                }
                editor
            } else {
                status
            }
            if !canType || desktop.draft.isRecording { Spacer(minLength: 0) }
            if desktop.picture.loading {
                ProgressView().controlSize(.small)
            } else if let preview = desktop.picture.image {
                Button { desktop.picture.clear() } label: {
                    Image(decorative: preview, scale: 2).resizable().scaledToFit()
                        .frame(maxWidth: 70, maxHeight: 38)
                        .clipShape(.rect(cornerRadius: KitRadius.small))
                        .overlay(RoundedRectangle(cornerRadius: KitRadius.small).strokeBorder(.primary.opacity(0.1)))
                }
                .buttonStyle(.plain).help("Dismiss this snapshot")
                .accessibilityLabel("Dismiss window snapshot")
            } else if desktop.picture.failed {
                Label("No preview", systemImage: "eye.slash").font(.caption)
                    .foregroundStyle(palette.textSecondary.color)
                    .help("Vetro needs an unchanged window with no editable fields or dialogs.")
            }
            if let target = desktop.appName ?? target {
                if canType, !desktop.draft.isRecording, desktop.mode == .review, !mac.ask.services.assistant.showOnly {
                    Button { choosing.toggle() } label: { targetChip(target, canChoose: true) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Current app, \(target). Choose another app.")
                        .accessibilityIdentifier("desktopAsk.app")
                        .help("Choose an app for your request")
                        .popover(isPresented: $choosing, arrowEdge: .top) {
                            DesktopAppPicker(mac: mac) { draft in
                                choosing = false
                                desktop.words = draft
                                bar.options = true
                                panel.expand()
                            }
                        }
                        .onChange(of: target) { choosing = false }
                } else {
                    targetChip(target)
                }
            }
            if canType {
                controls
            } else if !desktop.isBusy, desktop.remaining.isEmpty {
                Button("New Request", systemImage: "square.and.pencil") { desktop.reset() }
                    .labelStyle(.iconOnly).help("New request").disabled(!mac.ask.isOn || mac.activeSessionID != nil)
            }
            if mac.ask.services.link.connected {
                Button { mac.ask.services.link.disconnect() } label: {
                    Image(systemName: "link.circle.fill").font(.title2).foregroundStyle(palette.textAction.color)
                }.buttonStyle(.plain).help("Disconnect local tool").accessibilityLabel("Disconnect local tool")
            }
            options
        }
        .onChange(of: choosing || connecting) { bar.presentingOptions = choosing || connecting }
        .onDisappear { bar.presentingOptions = false }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 60)
        .background {
            let shape = RoundedRectangle(cornerRadius: KitRadius.panel)
            let light = desktop.voiceEdge(hoveringApproval: hoveringApproval)
            if optics.glass {
                shape.fill(KitPalette.standard.card.color.opacity(0.42))
                    .glassEffect(.regular, in: shape)
                    .overlay(shape.strokeBorder(light == .unlit ? .primary.opacity(0.12) : light.color, lineWidth: 1))
            } else {
                shape.fill(KitPalette.standard.card.color)
                    .overlay(shape.strokeBorder(light == .unlit ? .primary.opacity(0.25) : light.color, lineWidth: 1))
            }
        }
        .pillHighlight(in: RoundedRectangle(cornerRadius: KitRadius.panel))
    }

    private func targetChip(_ name: String, canChoose: Bool = false) -> some View {
        HStack(spacing: 5) {
            if desktop.filing != nil {
                Image(systemName: "folder.fill").foregroundStyle(palette.textAction.color)
                Text("Files")
            } else {
                if let icon = desktop.appIcon ?? icon {
                    Image(decorative: icon, scale: 2).resizable().frame(width: 21, height: 21)
                } else {
                    Image(systemName: "macwindow").foregroundStyle(palette.textSecondary.color)
                }
                Text(verbatim: name).lineLimit(1).truncationMode(.tail)
                if canChoose {
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                        .foregroundStyle(palette.textSecondary.color)
                }
            }
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 9)
        .frame(height: 32)
        .background(palette.badge.color.opacity(0.65), in: .capsule)
        .frame(maxWidth: 146, alignment: .trailing)
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var editor: some View {
        if desktop.draft.isRecording {
            Image(systemName: "mic.fill").foregroundStyle(palette.textDestructive.color)
            Text(verbatim: desktop.audioInput?.name ?? "Microphone").lineLimit(1)
            if let input = desktop.audioInput, desktop.draft.phase == .listening {
                DesktopVoiceMeter(input: input).id(ObjectIdentifier(input))
            }
        } else {
            TextField(prompt, text: $desktop.words)
                .textFieldStyle(.plain).font(.system(size: 15))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
                .onTapGesture { editing.wrappedValue = true }
                .focused(editing)
                .onSubmit { if canRun { run() } }
                .accessibilityIdentifier("desktopAsk.request")
        }
    }

    private var canRun: Bool { desktop.canStart }

    private var prompt: String {
        switch desktop.mode {
        case .plan: "Describe a goal or name an app…"
        case .review: "Ask Vetro to do something…"
        case .show: "Show me a control…"
        case .menus: "Find a menu command…"
        case .explore: "Ask about this window…"
        case .read: "Search visible text or ask for a total…"
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            if !desktop.draft.isRecording || mac.ask.services.preferences.listening == .hold {
                DesktopMicButton(mac: mac, desktop: desktop)
            }
            if !desktop.draft.isRecording {
                Button(action: run) {
                    Image(systemName: "arrow.up").font(.headline)
                        .foregroundStyle(canRun ? .white : palette.textSecondary.color)
                        .frame(width: 32, height: 32)
                        .background(
                            canRun ? KitTint.blue.color : palette.textSecondary.color.opacity(0.14),
                            in: .circle
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Start request")
                .accessibilityIdentifier("desktopAsk.find")
                .help("Start request (Return)")
                .disabled(!canRun)
            }
        }
    }

    private var options: some View {
        Menu {
            if mac.ask.services.link.connected {
                Button("Disconnect Local Tool") { mac.ask.services.link.disconnect() }
            } else if canType, target != nil, !desktop.draft.isRecording {
                Button("Connect Local Tool…") { connecting = true }
            }
            if desktop.canShowPicture(on: mac) {
                Button("Capture Window Preview for 10 Seconds") {
                    Task { await desktop.picture.take(on: mac) }
                }
                .disabled(desktop.picture.loading)
            }
            Button("Center Above Dock") { panel.center() }
            Button("Hide Ask Vetro") { panel.close() }.keyboardShortcut("w")
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Ask Vetro options")
        .popover(isPresented: $connecting, arrowEdge: .top) {
            DesktopLinkView(mac: mac) { connecting = false }
        }
        .accessibilityLabel("Ask Vetro options")
    }

    private var status: some View {
        HStack(spacing: 8) {
            if desktop.phase == .looking || desktop.phase == .acting {
                ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: desktop.statusLine).font(.body.weight(.medium)).lineLimit(1)
                if desktop.total > 1 {
                    ProgressView(value: Double(desktop.number), total: Double(desktop.total))
                        .frame(maxWidth: 155)
                        .accessibilityLabel("Step \(desktop.number) of \(desktop.total)")
                }
            }
            if let request = desktop.request, !desktop.hasResult {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let seconds = max(0, Int(request.started.duration(to: .now).components.seconds))
                    Text(verbatim: String(format: "%d:%02d", seconds / 60, seconds % 60))
                        .font(.caption.monospacedDigit()).foregroundStyle(palette.textSecondary.color)
                        .accessibilityLabel("\(seconds) seconds elapsed")
                }
            }
        }
        .accessibilityIdentifier("desktopAsk.status")
    }
}
