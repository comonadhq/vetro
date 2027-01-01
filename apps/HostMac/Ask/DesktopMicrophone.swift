import AccessibilityReader
import CoreProtocol
import Foundation

extension DesktopAsk {
    private static let longestReturn = Duration.seconds(1)

    func pressMicrophone(on mac: HostSessionController, while wish: (@MainActor () -> Bool)? = nil) async {
        let isWanted = wish ?? talk.makeWish()
        guard isWanted() else { return }
        if isListening { return await closeMicrophone() }
        if target(on: mac) == .blocked(.noWindow) { await returnToLastApp(on: mac) }
        guard isWanted() else { return }
        switch target(on: mac) {
        case let .blocked(block): talk.notice = .blocked(block)
        case .ready where mac.ask.services.link.isPending: talk.notice = .toolWaits
        case .ready: openMicrophone(on: mac)
        }
    }

    private func openMicrophone(on mac: HostSessionController) {
        talk.notice = nil
        mac.ask.services.preferences.nameChosenMicrophone()
        if mac.ask.services.preferences.microphoneChoices.isEmpty {
            fail(.audioEngineFailed(""), on: mac)
        } else if mac.ask.services.preferences.listening == .conversation {
            beginTalk(on: mac)
        } else if canPause || isPaused {
            beginCommands(on: mac)
        } else if takesNewRequest {
            if phase != .idle { reset() }
            beginVoice(on: mac)
        } else {
            talk.notice = .afterStep
        }
    }

    var takesNewRequest: Bool {
        guard remaining.isEmpty else { return phase == .idle }
        return switch phase {
        case .idle, .ended, .restoredWindow: true
        case .window(_, restore: true): !talk.isUndoing && talk.conversation.turns.last.map { $0.result == nil } != true
        default: false
        }
    }

    private func closeMicrophone() async {
        if draft.isRecording { return await draft.stop() }
        commands.clear()
        if case .blocked = talk.notice { talk.notice = nil }
        let isEnding = talk.closingSince == nil && talk.ear.phase == .finishing
        guard talk.ear.phase == .listening || isEnding, isHearing else { return endTalk(halts: false) }
        talk.closingSince = .now
        await talk.ear.stop()
    }

    func holdMicrophone(on mac: HostSessionController) {
        let isWanted = talk.makeWish()
        Task { await pressMicrophone(on: mac, while: isWanted) }
    }

    func releaseMicrophone() {
        talk.dropWish()
        guard stage != .asking else { return }
        Task { await draft.stop() }
    }

    private func returnToLastApp(on mac: HostSessionController) async {
        let own = ProcessInfo.processInfo.processIdentifier
        guard mac.frontmostAppObserver.frontmostProcessID == own else { return }
        let (options, access) = (mac.ask.services.preferences, mac.accessibilityChecker)
        let isTrusted = access.isAccessibilityTrusted()
        let apps = mac.fieldLeave.appSwitch.openApps().filter { app in
            app.hasWindow && options.permits(app.bundleID)
                && (!isTrusted || access.canControl(.app(bundleID: app.bundleID)))
        }
        guard let last = NextApp.choice(after: own, among: apps) else { return }
        await mac.fieldLeave.appSwitch.bringToFront(last.processID)
        let end = ContinuousClock.now + Self.longestReturn
        while target(on: mac) == .blocked(.noWindow), end > .now {
            guard await (try? Task.sleep(for: .milliseconds(40))) != nil else { return }
        }
    }

    func followTarget(on mac: HostSessionController) {
        guard !talk.isOn else { return }
        if case let .ended(.closed(block, wasOver)) = talk.notice {
            let isOver = mac.currentInputBlock == nil
            if isOver != wasOver { talk.notice = .ended(.closed(block, isOver: isOver)) }
        }
        guard case .blocked = talk.notice else { return }
        switch target(on: mac) {
        case let .blocked(block): talk.notice = .blocked(block)
        case .ready: talk.notice = words.isEmpty ? .ready : nil
        }
    }

    func closesTalk() -> Bool {
        guard let start = talk.closingSince else { return false }
        let isDone = !talk.ear.isRecording && talk.waiting == 0
        if isDone || start.duration(to: .now) > DesktopTalk.longestFinish { endTalk(halts: false) }
        return true
    }

    func hasLeftEar(on mac: HostSessionController) -> Bool {
        if let process = mac.frontmostAppObserver.frontmostProcessID,
           process == talk.earFront?.processID { return false }
        guard let front = talk.earFront else { return availableTarget(on: mac) != nil }
        return !stays(in: front, on: mac)
    }

    func dropWords() {
        if !talk.heard.isEmpty { talk.notice = .sayAgain }
        talk.ear.cancel()
        talk.ear.text = ""
        talk.heard = ""
        talk.clearGrounding()
    }
}
