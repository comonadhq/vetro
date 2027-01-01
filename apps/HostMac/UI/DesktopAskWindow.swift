import AppKit
import Observation
import SwiftUI

struct OtherAppInput {
    typealias Handler = (NSEvent) -> Void

    static let real = Self { NSEvent.addGlobalMonitorForEvents(matching: $0, handler: $1) }

    let start: @MainActor (NSEvent.EventTypeMask, @escaping Handler) -> Any?

    @MainActor
    func watch(_ kinds: NSEvent.EventTypeMask, _ handler: @escaping Handler) -> Any? {
        start(kinds, handler)
    }
}

@MainActor
final class DesktopAskWindow: NSObject, NSWindowDelegate {
    let bar = DesktopBar()
    var otherApps = OtherAppInput.real
    private var panel: NSPanel?
    var window: NSWindow? { panel }
    private var marker: NSPanel?
    private var takeoverMonitor: Any?
    private var escapeMonitor: Any?
    private var guideClickMonitor: Any?
    private var recordingClickMonitor: Any?
    private var spaces: Task<Void, Never>?
    private weak var link: DesktopLink?
    private weak var preferences: DesktopPreferences?
    private weak var desktop: DesktopAsk?

    func show(_ mac: HostSessionController, takesKeys: Bool = true) {
        let talk = mac.ask.services.desktop.talk
        if !talk.isOn, talk.notice?.isAboutVoice == true { talk.notice = nil }
        mac.ask.services.assistant.prepare()
        if let panel {
            if takesKeys { expand() } else { bar.expand() }
            panel.orderFrontRegardless()
            return
        }
        desktop = mac.ask.services.desktop
        preferences = mac.ask.services.preferences
        link = mac.ask.services.link
        bar.expand()
        let area = activeArea
        let shown = DesktopRequestPanel(
            contentRect: DesktopBar.Layout.entry.frame(in: area, near: nil),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        shown.title = "Ask Vetro"
        shown.check = { [weak desktop] in desktop?.check($0) }
        shown.allowsKeyFocus = { [weak self, weak desktop] in
            guard let self else { return true }
            return !self.bar.folded && desktop?.talk.recorder.isRecording != true
        }
        shown.takesReturn = { [weak desktop, weak mac] hand, isHeld in
            guard let desktop, let mac else { return false }
            return desktop.takeReturn(hand, isHeld: isHeld, on: mac)
        }
        shown.isReleasedWhenClosed = false
        shown.hidesOnDeactivate = false
        shown.isMovableByWindowBackground = true
        shown.backgroundColor = .clear
        shown.isOpaque = false
        shown.hasShadow = true
        shown.level = .floating
        shown.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        shown.delegate = self
        panel = shown
        showOnEachSpace(while: mac.ask.services.desktop)
        let view = NSHostingView(rootView: DesktopAskPanel(mac: mac, desktop: mac.ask.services.desktop))
        view.sizingOptions = []
        shown.contentView = view
        if takesKeys, shouldAutoFocus {
            shown.makeKeyAndOrderFront(nil)
        } else {
            shown.orderFrontRegardless()
        }
        bar.isVisible = shown.occlusionState.contains(.visible)
    }

    var shouldAutoFocus: Bool {
        guard !bar.folded else { return false }
        guard let desktop else { return true }
        if desktop.talk.recorder.isRecording { return false }
        return !desktop.isBusy || desktop.replacement != nil
    }

    private var activeArea: CGRect {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        return screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
    }

    func resize(_ layout: DesktopBar.Layout, height: CGFloat, animated: Bool) {
        guard let panel else { return }
        let anchor = CGPoint(x: panel.frame.midX, y: panel.frame.minY)
        let target = layout.frame(in: panel.screen?.visibleFrame ?? activeArea, near: anchor, height: height)
        guard target != panel.frame else { return }
        if animated, panel.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.21
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true)
        }
    }

    func center() {
        guard let panel else { return }
        let area = panel.screen?.visibleFrame ?? activeArea
        panel.setFrameOrigin(CGPoint(x: area.midX - panel.frame.width / 2, y: area.minY + 24))
    }

    func expand() {
        bar.expand()
        if shouldAutoFocus { panel?.makeKey() }
    }

    func yieldKeyFocus() {
        guard let panel, panel.isVisible, panel.isKeyWindow || NSApp.keyWindow === panel else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    private func showOnEachSpace(while desktop: DesktopAsk) {
        spaces?.cancel()
        spaces = Task { [weak self, weak desktop] in
            for await isListening in Observations({ @MainActor in desktop?.isListening == true }) {
                self?.panel?.collectionBehavior = [
                    isListening ? .canJoinAllSpaces : .moveToActiveSpace, .fullScreenAuxiliary
                ]
            }
        }
    }

    func fold() {
        guard let desktop, !desktop.isBusy, desktop.remaining.isEmpty else { return }
        desktop.endTalk()
        desktop.talk.recorder.cancel()
        desktop.reset()
        desktop.talk.clearUndoHistory()
        desktop.talk.notice = nil
        bar.fold()
        yieldKeyFocus()
    }

    func close() {
        panel?.close()
    }

    func observeTakeover(_ handler: (@MainActor (Int64) -> Void)?) {
        if let takeoverMonitor { NSEvent.removeMonitor(takeoverMonitor) }
        takeoverMonitor = nil
        guard panel != nil, let handler else { return }
        let events: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        takeoverMonitor = otherApps.watch(events) { event in
            if event.type == .scrollWheel, !event.momentumPhase.isEmpty { return }
            guard let source = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) else { return }
            handler(source)
        }
    }

    func observeEscape(_ handler: (@MainActor (Int64) -> Void)?) {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        guard panel != nil, let handler else { return }
        escapeMonitor = otherApps.watch(.keyDown) { event in
            guard event.keyCode == 53,
                  let source = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) else { return }
            handler(source)
        }
    }

    func observeGuideClick(_ handler: (@MainActor (Int64, CGPoint, Bool) -> Void)?) {
        if let guideClickMonitor { NSEvent.removeMonitor(guideClickMonitor) }
        guideClickMonitor = nil
        guard panel != nil, let handler else { return }
        guideClickMonitor = otherApps.watch([.leftMouseDown, .leftMouseUp]) { event in
            guard let cgEvent = event.cgEvent else { return }
            let source = cgEvent.getIntegerValueField(.eventSourceUnixProcessID)
            handler(source, cgEvent.location, event.type == .leftMouseUp)
        }
    }

    func observeRecordingInput(_ handler: (@MainActor (DesktopSkillRecorder.HardwareInput) -> Void)?) {
        if let recordingClickMonitor { NSEvent.removeMonitor(recordingClickMonitor) }
        recordingClickMonitor = nil
        guard panel != nil, let handler else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .keyDown, .scrollWheel]
        recordingClickMonitor = otherApps.watch(mask) { event in
            guard let cgEvent = event.cgEvent else { return }
            let source = cgEvent.getIntegerValueField(.eventSourceUnixProcessID)
            switch event.type {
            case .leftMouseDown:
                handler(.mouseDown(source: source, point: cgEvent.location))
            case .leftMouseUp:
                handler(.mouseUp(source: source, point: cgEvent.location))
            case .keyDown:
                handler(Self.recordedKeyInput(source: source, event: event))
            case .scrollWheel:
                guard event.momentumPhase.isEmpty, abs(event.scrollingDeltaY) >= 1 else { return }
                handler(.scroll(source: source, down: event.scrollingDeltaY < 0))
            default:
                break
            }
        }
    }

    static func recordedKeyInput(source: Int64, event: NSEvent) -> DesktopSkillRecorder.HardwareInput {
        var modifiers: DesktopSkillRecorder.KeyModifiers = []
        if event.modifierFlags.contains(.command) { modifiers.insert(.shortcut) }
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        let characters = modifiers.isDisjoint(with: [.shortcut, .control])
            ? event.characters
            : event.charactersIgnoringModifiers
        return .keyDown(source: source, keyCode: event.keyCode, characters: characters, modifiers: modifiers)
    }

    func windowDidChangeOcclusionState(_: Notification) {
        bar.isVisible = panel?.occlusionState.contains(.visible) == true
    }

    func windowDidBecomeKey(_: Notification) { bar.isKey = true }

    func windowDidResignKey(_: Notification) { bar.isKey = false }

    func windowWillClose(_: Notification) {
        (bar.isVisible, bar.isKey) = (false, false)
        spaces?.cancel()
        observeTakeover(nil)
        observeEscape(nil)
        observeGuideClick(nil)
        observeRecordingInput(nil)
        link?.disconnect()
        desktop?.endTalk()
        desktop?.cancel()
        desktop?.reset()
        desktop?.talk.forgetAll()
        desktop?.talk.notice = nil
        (bar.options, bar.page) = (false, nil)
        mark(nil)
        panel?.contentView = nil
        panel = nil
    }

    func mark(_ rect: CGRect?) {
        guard let rect, let screen = NSScreen.screens.first else {
            marker?.orderOut(nil)
            marker = nil
            return
        }
        let area = NSRect(x: rect.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        let screenArea = NSScreen.screens.first { $0.frame.contains(CGPoint(x: area.midX, y: area.midY)) }
        let highlight = DesktopHighlight(
            target: area,
            visible: screenArea?.visibleFrame ?? screen.visibleFrame,
            style: preferences?.pointer ?? .outline,
            tint: preferences?.tint ?? .blue,
            label: desktop?.highlightLabel ?? "Here"
        )
        if let marker, preferences?.glide == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            (marker.contentView as? NSHostingView<DesktopHighlight>)?.rootView = highlight
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                marker.animator().setFrame(highlight.frame, display: true)
            }
            return
        }
        marker?.orderOut(nil)
        let outline = NSPanel(
            contentRect: highlight.frame,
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
        let view = NSHostingView(rootView: highlight)
        view.sizingOptions = []
        outline.contentView = view
        outline.orderFrontRegardless()
        marker = outline
    }
}

extension DesktopAsk {
    var highlightLabel: String {
        if currentMode == .show, total > 1 { return "Step \(number) of \(total)" }
        return switch phase {
        case .review(_, .turnOn, _): "Turn On"
        case .review(_, .turnOff, _): "Turn Off"
        case .review(_, .type, _), .text: "Add Text"
        case .review(_, .press, _): "Press"
        case .reading: "Read"
        case .choose: "Select"
        default: "Here"
        }
    }
}

struct DesktopHighlight: View {
    let target: CGRect
    let visible: CGRect
    let style: DesktopPreferences.Pointer
    let tint: DesktopPreferences.Tint
    let label: String

    private static let lineWidth: CGFloat = 3

    private var tagHeight: CGFloat { style == .tag ? 24 : 0 }
    var below: Bool { target.maxY + 5 + tagHeight > visible.maxY }
    var frame: CGRect {
        let margin: CGFloat = style == .glow ? 14 : 5
        let ring = target.insetBy(dx: -margin, dy: -margin)
        let width = style == .tag ? max(96 + 2 * abs(shift), ring.width) : ring.width
        return CGRect(
            x: ring.midX - width / 2,
            y: ring.minY - (below ? tagHeight : 0),
            width: width,
            height: ring.height + tagHeight
        )
    }

    private var color: Color {
        switch tint {
        case .violet: KitTint.indigo.color
        case .blue: KitTint.blue.color
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if style == .tag, !below { tag }
            RoundedRectangle(cornerRadius: KitRadius.inner).strokeBorder(color, lineWidth: Self.lineWidth)
                .shadow(color: color.opacity(style == .glow ? 1 : 0), radius: 5)
                .frame(width: target.width + 10, height: target.height + 10)
            if style == .tag, below { tag }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    private var tag: some View {
        Label(label, systemImage: below ? "arrow.up" : "arrow.down")
            .font(.caption.bold()).foregroundStyle(.white)
            .padding(.horizontal, 8).frame(height: 21)
            .background(color, in: .capsule)
            .frame(height: tagHeight)
            .offset(x: shift)
    }

    private var shift: CGFloat {
        let left = min(visible.minX + 48, visible.midX)
        let right = max(visible.maxX - 48, visible.midX)
        return max(left, min(target.midX, right)) - target.midX
    }
}

private struct DesktopAskPanel: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    var body: some View {
        DesktopAskView(mac: mac, desktop: desktop)
            .modifier(VetroOptics(visible: mac.ask.services.panel.bar.isVisible))
    }
}

struct DesktopVoiceSafetyModifier: ViewModifier {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let panel: DesktopAskWindow

    private var canEmergencyStop: Bool {
        desktop.isListening || desktop.isBusy || !desktop.remaining.isEmpty
            || desktop.readingAnswer || desktop.talk.recorder.isRecording
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: desktop.awaitsApproval, initial: true) { _, isWaiting in
                mac.ask.services.shortcut.awaitApproval(isWaiting, on: mac)
            }
            .onChange(of: !desktop.talk.undo.isEmpty, initial: true) { _, hasUndo in
                mac.ask.services.shortcut.awaitUndo(hasUndo, on: mac)
            }
            .onChange(of: canEmergencyStop, initial: true) { _, active in
                if active {
                    let target = desktop
                    panel.observeEscape { [weak target] source in
                        guard source == 0 else { return }
                        target?.handleHardwareEscape()
                    }
                } else {
                    panel.observeEscape(nil)
                }
            }
            .onChange(of: desktop.isGuidingInteractiveStep, initial: true) { _, guiding in
                if guiding {
                    let target = desktop
                    let host = mac
                    panel.observeGuideClick { [weak target, weak host] source, point, isMouseUp in
                        guard let host else { return }
                        target?.handleGuideHardwareClick(source: source, at: point, isMouseUp: isMouseUp, on: host)
                    }
                } else {
                    panel.observeGuideClick(nil)
                }
            }
            .onChange(of: desktop.talk.recorder.isRecording, initial: true) { _, recording in
                if recording {
                    panel.yieldKeyFocus()
                    let target = desktop
                    let host = mac
                    panel.observeRecordingInput { [weak target, weak host] input in
                        guard let host else { return }
                        target?.talk.recorder.enqueueHardwareInput(input, on: host)
                    }
                } else {
                    panel.observeRecordingInput(nil)
                }
            }
            .onDisappear { panel.observeRecordingInput(nil) }
    }
}
