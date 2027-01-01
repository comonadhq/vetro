import AppKit
import Carbon.HIToolbox
import CoreProtocol
import Foundation
import InputEngine
import Observation

@MainActor
@Observable
final class DesktopShortcut {
    enum Key: String, CaseIterable {
        case off, letter, space, enter, undo, watch

        static let choices = [Self.off, .letter, .space]

        var title: String {
            switch self {
            case .off: "Off"
            case .letter: "⌃⇧V"
            case .space: "⌃⇧Space"
            case .enter: "⌃⇧↩"
            case .undo: "⌃⌥Z"
            case .watch: "⌃⌥W"
            }
        }

        func scancode(on layout: MacKeyLayout) -> UInt16 {
            switch self {
            case .off, .space: UInt16(kVK_Space)
            case .enter: UInt16(kVK_Return)
            case .letter: layout.press(ofLabel: UInt16(kVK_ANSI_V), with: [.control, .shift]).scancode
            case .undo: layout.press(ofLabel: UInt16(kVK_ANSI_Z), with: [.control, .option]).scancode
            case .watch: layout.press(ofLabel: UInt16(kVK_ANSI_W), with: [.control, .option]).scancode
            }
        }
    }

    private static let preference = "uk.co.comonad.vetro.host.askShortcut"
    private let defaults: UserDefaults?
    typealias Register = @MainActor (Key, _ scancode: UInt16, @escaping @MainActor () -> Void) -> Bool
    private let register: Register
    private let registerTyping: Register
    private(set) var typingUnavailable = false
    private var typingKey = Key.off
    private let registerApproval: Register
    private(set) var approvalKey = Key.off
    private let registerUndo: Register
    private(set) var undoKey = Key.off
    private let registerWatch: Register
    private(set) var watchKey = Key.off
    private(set) var selection: Key
    private(set) var unavailable = false
    private var active = Key.off
    private var isHeld = false
    private var layout = MacKeyLayout()

    init(
        defaults: UserDefaults?,
        register: @escaping Register = SystemAskKey.main.register,
        registerTyping: Register? = nil,
        registerApproval: @escaping Register = SystemAskKey.approval.register,
        registerUndo: Register? = nil,
        registerWatch: Register? = nil
    ) {
        self.defaults = defaults
        self.register = register
        let fallbackTyping: Register = defaults == nil ? { @MainActor _, _, _ in true } : SystemAskKey.typing.register
        self.registerTyping = registerTyping ?? fallbackTyping
        self.registerApproval = registerApproval
        let fallbackUndo: Register = defaults == nil ? { @MainActor _, _, _ in true } : SystemAskKey.undo.register
        self.registerUndo = registerUndo ?? fallbackUndo
        let fallbackWatch: Register = defaults == nil ? { @MainActor _, _, _ in true } : SystemAskKey.watch.register
        self.registerWatch = registerWatch ?? fallbackWatch
        let saved = defaults?.string(forKey: Self.preference).flatMap(Key.init) ?? .off
        selection = Key.choices.contains(saved) ? saved : .off
    }

    var needsChoice: Bool { selection == .off || unavailable }
    func line(for listening: DesktopPreferences.Listening) -> String {
        if unavailable { return "Another app uses this key. Choose another." }
        if selection == .off { return "Choose a key that opens Ask from any app." }
        let use = switch listening {
        case .conversation: "Press it in any app to talk, and again to stop."
        case .hold: "Hold it in any app to talk, and let go to finish."
        case .tap, .pause, .wake, .continuous: "Opens Ask from any app. Press it again during a request to stop."
        }
        return typingUnavailable ? use : use + " Add Option to pause a review and type."
    }

    var otherKey: Key { selection == .space ? .letter : .space }
    var offer: String {
        if unavailable { return "Another app uses \(selection.title). Choose a different key, or none." }
        let key = selection == .off ? Key.space : selection
        let use = "Press \(key.title) in any app to talk, and again to stop."
        return key == .space ? use + " Some code editors use the same key." : use
    }

    func awaitApproval(_ isWaiting: Bool, on mac: HostSessionController) {
        let next = isWaiting && mac.ask.isOn && mac.activeSessionID == nil && !mac.ask.services.link.isPending
            ? Key.enter : .off
        guard next != approvalKey else { return }
        let scancode = next.scancode(on: layout)
        let success = registerApproval(next, scancode) { [weak mac] in
            let hand = DesktopHand(SystemAskKey.isDown(scancode) ? .hardware : .program)
            guard let mac, mac.ask.isOn, mac.activeSessionID == nil else { return }
            let desktop = mac.ask.services.desktop
            let card = desktop.talk.changedAt
            Task { await desktop.approveByHand(hand, shown: card, on: mac, desktop.approveShown) }
        }
        approvalKey = success ? next : .off
    }

    func awaitUndo(_ hasUndo: Bool, on mac: HostSessionController) {
        let next = hasUndo && mac.ask.isOn && mac.activeSessionID == nil && !mac.ask.services.link.isPending
            ? Key.undo : .off
        guard next != undoKey else { return }
        let scancode = next.scancode(on: layout)
        let success = registerUndo(next, scancode) { [weak mac] in
            let hand = DesktopHand(SystemAskKey.isDown(scancode) ? .hardware : .program)
            guard let mac, mac.ask.isOn, mac.activeSessionID == nil else { return }
            let desktop = mac.ask.services.desktop
            Task { await desktop.undoLastAction(on: mac, hand: hand) }
        }
        undoKey = success ? next : .off
    }

    func select(_ key: Key, on mac: HostSessionController) {
        selection = key
        defaults?.set(key.rawValue, forKey: Self.preference)
        update(on: mac)
    }

    private func updateTyping(on mac: HostSessionController) {
        let key = mac.ask.isOn && mac.activeSessionID == nil ? active : .off
        typingUnavailable = false
        guard key != typingKey else { return }
        let success = registerTyping(key, key.scancode(on: layout)) { [weak self, weak mac] in
            guard let self, let mac, self.typingKey == key, key != .off,
                  mac.ask.isOn, mac.activeSessionID == nil, mac.currentInputBlock == nil,
                  !mac.ask.services.link.isPending else { return }
            let desktop = mac.ask.services.desktop
            if desktop.isBusy {
                desktop.beginReplacement(on: mac)
                guard desktop.replacement != nil else { return }
            } else {
                guard desktop.remaining.isEmpty, !desktop.draft.isRecording else { return }
                if case .ended = desktop.phase { desktop.reset() }
                desktop.rememberPointer(on: mac)
            }
            mac.ask.services.panel.show(mac)
        }
        typingKey = success ? key : .off
        typingUnavailable = !success
    }

    private static func stopWork(of desktop: DesktopAsk) -> Bool {
        if desktop.draft.isRecording {
            desktop.draft.cancel()
        } else if desktop.talk.isOn {
            desktop.stopTalking()
        } else if desktop.isBusy || !desktop.remaining.isEmpty {
            if desktop.filing?.stopAfterCurrentFile() != true { desktop.cancel() }
        } else {
            return false
        }
        return true
    }

    private static func open(_ desktop: DesktopAsk, on mac: HostSessionController, canHold: Bool) {
        if case .ended = desktop.phase { desktop.reset() }
        desktop.rememberPointer(on: mac)
        mac.ask.services.panel.show(mac)
        guard canHold else { return }
        switch mac.ask.services.preferences.listening {
        case .hold: desktop.holdMicrophone(on: mac)
        case .conversation: Task { await desktop.pressMicrophone(on: mac) }
        case .tap, .pause, .wake, .continuous: break
        }
    }

    private func updateWatch(on mac: HostSessionController) {
        let next = mac.ask.isOn && mac.activeSessionID == nil && !mac.ask.services.link.isPending ? Key.watch : .off
        guard next != watchKey else { return }
        let scancode = next.scancode(on: layout)
        let success = registerWatch(next, scancode) { [weak mac] in
            let hand = DesktopHand(SystemAskKey.isDown(scancode) ? .hardware : .program)
            guard let mac, mac.ask.isOn, mac.activeSessionID == nil else { return }
            mac.ask.services.desktop.toggleWatchAndLearn(on: mac, hand: hand)
        }
        watchKey = success ? next : .off
    }

    func update(on mac: HostSessionController) {
        defer {
            updateTyping(on: mac)
            updateWatch(on: mac)
        }
        let next = mac.ask.isOn && mac.activeSessionID == nil ? selection : .off
        unavailable = false
        guard active != next else { return }
        endHold(on: mac)
        let success = register(next, next.scancode(on: layout)) { [weak self, weak mac] in
            guard let mac, mac.ask.isOn, mac.activeSessionID == nil else { return }
            let desktop = mac.ask.services.desktop
            if Self.stopWork(of: desktop) { return }
            guard mac.currentInputBlock == nil else { return }
            self?.isHeld = true
            Self.open(desktop, on: mac, canHold: next != .off)
        }
        if defaults != nil {
            SystemAskKey.release = { [weak self, weak mac] in
                if let mac { self?.endHold(on: mac) }
            }
        }
        active = success ? next : .off
        unavailable = !success
    }

    private func endHold(on mac: HostSessionController) {
        guard isHeld else { return }
        isHeld = false
        guard mac.ask.services.preferences.listening == .hold else { return }
        mac.ask.services.desktop.releaseMicrophone()
    }

    func useLayout(_ next: MacKeyLayout, on mac: HostSessionController) {
        let moved = Key.allCases.filter { $0.scancode(on: layout) != $0.scancode(on: next) }
        layout = next
        guard !moved.isEmpty else { return }
        let hasUndo = moved.contains(undoKey)
        if hasUndo { awaitUndo(false, on: mac) }
        if moved.contains(active) { active = .off }
        if moved.contains(typingKey) { typingKey = .off }
        if moved.contains(watchKey) { watchKey = .off }
        update(on: mac)
        if hasUndo { awaitUndo(true, on: mac) }
    }

    static func isAskKey(
        _ keyCode: UInt16,
        with flags: NSEvent.ModifierFlags,
        on layout: @autoclosure () -> MacKeyLayout = .currentSystem()
    ) -> Bool {
        let keys: [Key] = switch flags.intersection([.control, .option, .command, .shift]) {
        case [.control, .option]: [.undo]
        case [.control, .shift]: [.letter, .enter, .space]
        default: []
        }
        guard !keys.isEmpty else { return false }
        let layout = layout()
        return keys.contains { $0.scancode(on: layout) == keyCode }
    }
}

private let askKeySignature: UInt32 = 0x5674_724F

@MainActor
private final class SystemAskKey {
    static let main = SystemAskKey(id: 1, modifiers: UInt32(controlKey | shiftKey))
    static let typing = SystemAskKey(id: 2, modifiers: UInt32(controlKey | shiftKey | optionKey))
    static let approval = SystemAskKey(id: 3, modifiers: UInt32(controlKey | shiftKey))
    static let undo = SystemAskKey(id: 4, modifiers: UInt32(controlKey | optionKey))
    static let watch = SystemAskKey(id: 5, modifiers: UInt32(controlKey | optionKey))
    static func isDown(_ scancode: UInt16) -> Bool { CGEventSource.keyState(.hidSystemState, key: scancode) }
    private static var handler: EventHandlerRef?
    static var release: (@MainActor () -> Void)?

    private let id: UInt32
    private let modifiers: UInt32
    private var held = false
    private var shortcut: EventHotKeyRef?
    private var invoke: (@MainActor () -> Void)?

    private init(id: UInt32, modifiers: UInt32) {
        self.id = id
        self.modifiers = modifiers
    }

    func register(_ key: DesktopShortcut.Key, scancode: UInt16, action: @escaping @MainActor () -> Void) -> Bool {
        if let shortcut { UnregisterEventHotKey(shortcut) }
        shortcut = nil
        held = false
        invoke = nil
        guard key != .off else { return true }
        let target = GetApplicationEventTarget()
        if Self.handler == nil {
            var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
            }
            guard InstallEventHandler(target, Self.callback, 2, &events, nil, &Self.handler) == noErr
            else { return false }
        }
        let identifier = EventHotKeyID(signature: askKeySignature, id: id)
        let status = RegisterEventHotKey(
            UInt32(scancode), modifiers, identifier, target, UInt32(kEventHotKeyExclusive), &shortcut
        )
        guard status == noErr else { return false }
        invoke = action
        return true
    }

    private static let callback: EventHandlerUPP = { _, event, _ in
        var identifier = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &identifier
        )
        guard status == noErr, identifier.signature == askKeySignature, [1, 2, 3, 4, 5].contains(identifier.id) else {
            return OSStatus(eventNotHandledErr)
        }
        let up = GetEventKind(event) == UInt32(kEventHotKeyReleased)
        let id = identifier.id
        MainActor.assumeIsolated {
            let key = switch id {
            case main.id: main
            case typing.id: typing
            case approval.id: approval
            case undo.id: undo
            default: watch
            }
            if up {
                guard key.held else { return }
                key.held = false
                if key === main { release?() }
            } else if !key.held {
                key.held = true
                key.invoke?()
            }
        }
        return noErr
    }
}
