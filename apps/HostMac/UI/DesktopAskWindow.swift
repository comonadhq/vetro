import AppKit
import AskEngine
import CoreProtocol
import SwiftUI

@MainActor
final class DesktopAskWindow: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var marker: NSPanel?
    private weak var desktop: DesktopAsk?

    func show(_ mac: HostSessionController) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        desktop = mac.ask.services.desktop
        let shown = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 410, height: 320),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        shown.title = "Ask Vetro"
        shown.isReleasedWhenClosed = false
        shown.hidesOnDeactivate = false
        shown.level = .floating
        shown.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        shown.contentMinSize = NSSize(width: 360, height: 250)
        shown.delegate = self
        shown.contentView = NSHostingView(rootView: DesktopAskView(mac: mac, desktop: mac.ask.services.desktop))
        if let screen = NSScreen.main?.visibleFrame {
            shown.setFrameTopLeftPoint(NSPoint(x: screen.maxX - shown.frame.width - 20, y: screen.maxY - 20))
        }
        panel = shown
        shown.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.close()
    }

    func windowWillClose(_: Notification) {
        desktop?.reset()
        mark(nil)
        panel?.contentView = nil
        panel = nil
    }

    func mark(_ rect: CGRect?) {
        marker?.orderOut(nil)
        marker = nil
        guard let rect, let screen = NSScreen.screens.first else { return }
        let area = NSRect(x: rect.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        let outline = NSPanel(
            contentRect: area.insetBy(dx: -5, dy: -5),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        outline.backgroundColor = .clear
        outline.isOpaque = false
        outline.hidesOnDeactivate = false
        outline.ignoresMouseEvents = true
        outline.hasShadow = false
        outline.level = .statusBar
        outline.contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius: 7).strokeBorder(
            .blue,
            lineWidth: 3
        ))
        outline.orderFrontRegardless()
        marker = outline
    }
}

private struct DesktopAskView: View {
    let mac: HostSessionController
    @Bindable var desktop: DesktopAsk
    @State private var consent = false
    @State private var work: Task<Void, Never>?
    @FocusState private var editing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label {
                    Text(verbatim: desktop.appName ?? "Ask Vetro")
                } icon: {
                    if let icon = desktop.appIcon {
                        Image(decorative: icon, scale: 3)
                            .resizable()
                            .frame(width: 26, height: 26)
                    } else {
                        Image(systemName: "sparkle.magnifyingglass")
                    }
                }
                .font(.headline)
                if mac.activeSessionID != nil {
                    Text("Use Ask in Commands on the connected device, or end the session to ask on this Mac.")
                } else if !mac.ask.isOn {
                    Text("Find controls in the front window and review each step on this Mac. No phone is needed.")
                    Button("Turn On Ask…") { consent = true }.buttonStyle(.kit(.prominent))
                } else {
                    content
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .sheet(isPresented: $consent) { AskConsentSheet(controller: mac) }
        .onChange(of: desktop.phase, initial: true) { _, phase in
            editing = !desktop.isBusy && desktop.remaining.isEmpty
            mac.ask.services.panel.mark(target(of: phase).flatMap(desktop.frame))
        }
        .onDisappear {
            work?.cancel()
            desktop.reset()
        }
    }

    @ViewBuilder private var content: some View {
        if desktop.isBusy {
            Text(verbatim: desktop.words).font(.callout)
        }
        switch desktop.phase {
        case .idle: composer
        case .looking, .acting:
            ProgressView(desktop.phase == .looking ? "Looking at controls…" : "Applying step…")
        case let .choose(controls, method):
            source(method)
            ForEach(controls) { control in
                Button {
                    desktop.choose(control, on: mac)
                } label: {
                    if choicesHaveSameName(control, in: controls), let index = controls.firstIndex(of: control) {
                        Text("\(control.name) · \(index + 1) of \(controls.count)")
                    } else {
                        Text(verbatim: control.name)
                    }
                }
                .buttonStyle(.kit())
                .onHover { over in
                    mac.ask.services.panel.mark(over ? desktop.frame(of: control) : nil)
                }
            }
        case let .text(control, method):
            source(method)
            Text("Append text to “\(control.name)”.")
            TextField("Text to add", text: $desktop.typed, axis: .vertical)
            Button("Review") { desktop.reviewText(on: mac) }
                .disabled(desktop.typed.isEmpty || desktop.typed.utf8.count > AskWireLimits.maxTypedBytes)
        case let .review(control, action, method):
            source(method)
            review(control, action: action)
        case let .show(control, method):
            source(method)
            Text("Click “\(control.name)” yourself. Vetro will not press it.")
        case let .ended(end):
            Text(end.desktopMessage).font(.callout).accessibilityIdentifier("desktopAsk.outcome")
            if let next = desktop.remaining.first {
                Text(verbatim: next.value)
                Button("Continue") { work = Task { await desktop.next(on: mac) } }
                    .buttonStyle(.kit(.prominent))
            } else {
                composer
            }
        }
        if desktop.isBusy || !desktop.remaining.isEmpty {
            Button("Stop") {
                work?.cancel()
                desktop.cancel()
            }
            .buttonStyle(.kit())
            .keyboardShortcut(.cancelAction)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Click the app you want to use. Ask for a control in its front window, such as “Next Page”.")
            TextField("What should this Mac do?", text: $desktop.words, axis: .vertical)
                .lineLimit(2 ... 5)
                .textFieldStyle(.roundedBorder)
                .focused($editing)
                .accessibilityIdentifier("desktopAsk.request")
            Text("Separate steps with “then”. Each action needs your approval.")
                .foregroundStyle(.secondary).font(.callout)
            HStack {
                Button("Find Step") { work = Task { await desktop.find(on: mac) } }
                    .buttonStyle(.kit(.prominent))
                    .disabled((try? AskPlan(desktop.words)) == nil)
                    .accessibilityIdentifier("desktopAsk.find")
                Spacer()
                Text(mac.ask.services.assistant.provider.title).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func source(_ method: AskMethod) -> some View {
        if method == .model {
            Text("AI suggestion. Check the highlighted control.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func review(_ control: ScreenControl, action: AskAction) -> some View {
        switch action {
        case .press: Text("Press “\(control.name)” in this app?")
        case .turnOn: Text("Turn on “\(control.name)”?")
        case .turnOff: Text("Turn off “\(control.name)”?")
        case let .type(text):
            Text("Append this text to “\(control.name)” without pressing Return?")
            Text(verbatim: text).textSelection(.enabled)
        }
        if control.isInWebPage { Text("This control belongs to a web page.").foregroundStyle(.secondary) }
        Button("Approve Step") { work = Task { await desktop.approve(on: mac) } }
            .buttonStyle(.kit(.prominent))
            .accessibilityIdentifier("desktopAsk.approve")
    }

    private func choicesHaveSameName(_ control: ScreenControl, in controls: [ScreenControl]) -> Bool {
        controls.contains { $0.id != control.id && $0.name == control.name }
    }

    private func target(of phase: DesktopAsk.Phase) -> ScreenControl? {
        switch phase {
        case let .text(control, _), let .show(control, _), let .review(control, _, _): control
        default: nil
        }
    }
}

private extension AskEnd {
    var desktopMessage: String {
        switch self {
        case .done: "Step complete."
        case .alreadySet: "Already set."
        case .changed, .notInPicture: "The window changed or the control is covered. Check the app and try again."
        case .noWindow: "Click a window in another app first."
        case .protectedApp: "Ask is unavailable in this app."
        case .blocked(.accessibilityMissing): "Allow Vetro to control this app in Privacy & Security → Accessibility."
        case .blocked: "Input is blocked. Check View-Only, the lock screen or any open password field."
        case .modelNotOnThisMac, .modelTurnedOff, .modelNotReady, .modelRefused, .otherLanguage:
            "The model could not choose a control. Try its exact name."
        case .nothingFound, .unclear: "No match. Try the exact name of a control in the front window."
        case .stopped: "Stopped."
        default: "Vetro could not confirm this step. Check the app before trying again."
        }
    }
}
