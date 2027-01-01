import Carbon.HIToolbox
import Foundation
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
    }

    private static let preference = "uk.co.comonad.vetro.host.askShortcut"
    private let defaults: UserDefaults?
    typealias Register = @MainActor (Key, @escaping @MainActor () -> Void) -> Bool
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
        let fallbackTyping: Register = defaults == nil ? { @MainActor _, _ in true } : SystemAskKey.typing.register
        self.registerTyping = registerTyping ?? fallbackTyping
        self.registerApproval = registerApproval
        let fallbackUndo: Register = defaults == nil ? { @MainActor _, _ in true } : SystemAskKey.undo.register
        self.registerUndo = registerUndo ?? fallbackUndo
        let fallbackWatch: Register = defaults == nil ? { @MainActor _, _ in true } : SystemAskKey.watch.register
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
        let success = registerApproval(next) { [weak mac] in
            let hand = DesktopHand(SystemAskKey.isReturnDown ? .hardware : .program)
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
        let success = registerUndo(next) { [weak mac] in
            let hand = DesktopHand(SystemAskKey.isZDown ? .hardware : .program)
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
        let success = registerTyping(key) { [weak self, weak mac] in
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
        let success = registerWatch(next) { [weak mac] in
            let hand = DesktopHand(SystemAskKey.isWDown ? .hardware : .program)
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
        let success = register(next) { [weak mac] in
            guard let mac, mac.ask.isOn, mac.activeSessionID == nil else { return }
            let desktop = mac.ask.services.desktop
            if Self.stopWork(of: desktop) { return }
            guard mac.currentInputBlock == nil else { return }
            Self.open(desktop, on: mac, canHold: next != .off)
        }
        if defaults != nil {
            SystemAskKey.release = { [weak mac] in
                guard let mac, mac.ask.services.preferences.listening == .hold else { return }
                mac.ask.services.desktop.releaseMicrophone()
            }
        }
        active = success ? next : .off
        unavailable = !success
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
    static var isReturnDown: Bool { CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_Return)) }
    static var isZDown: Bool { CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_ANSI_Z)) }
    static var isWDown: Bool { CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_ANSI_W)) }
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

    func register(_ key: DesktopShortcut.Key, action: @escaping @MainActor () -> Void) -> Bool {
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
        let code = switch key {
        case .letter: kVK_ANSI_V
        case .enter: kVK_Return
        case .undo: kVK_ANSI_Z
        case .watch: kVK_ANSI_W
        case .space, .off: kVK_Space
        }
        let identifier = EventHotKeyID(signature: askKeySignature, id: id)
        let status = RegisterEventHotKey(
            UInt32(code), modifiers, identifier, target, UInt32(kEventHotKeyExclusive), &shortcut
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
