import AccessibilityReader
import AgentHook
import AskEngine
import CoreGraphics
import CoreProtocol
import Foundation
import Observation

@MainActor
@Observable
final class DesktopLink {
    private static let stopped = "Stopped. Check Ask Vetro and request a fresh look."
    private var server: AgentHookServer?
    private(set) var connection: UUID?
    private var expiry: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?
    private var peer: Data?
    private(set) var reportedClient: DesktopClient?
    weak var desktop: DesktopAsk?
    private var references: [UUID: ScreenControl] = [:]
    private var snapshot: ScreenLook?
    var validUntil: ContinuousClock.Instant?
    var pending: DesktopAsk.Request?
    var opening: DesktopAsk.Request?
    typealias Capture = @Sendable (CGRect, FrontApp, @Sendable () -> Bool) async -> CGImage?
    var capture: Capture = { frame, front, valid in
        await DesktopImageReader.capture(frame, front: front, limit: 960, while: valid)
    }

    var sharedText: String?
    var drawing: (id: UUID, canvas: WindowCanvas)?
    private(set) var options = Options()
    private(set) var front: FrontApp?
    private(set) var readOnly = true
    var isPending: Bool { pending != nil }
    var connected: Bool { front != nil }
    var accessSummary: String {
        let scope = readOnly ? "Read only" : "Review each step"
        if let reportedClient { return "Reports \(reportedClient.rawValue) · \(scope)" }
        if peer != nil { return "Unknown assistant · \(scope)" }
        if let client = options.client { return "Waiting for \(client.rawValue) · \(scope)" }
        return "Waiting for an assistant · \(scope)"
    }

    var failed = false

    struct Options {
        var images = false
        var destinations = false
        var drawing = false
        var minutes = 10
        var client: DesktopClient?
    }

    func connect(
        on mac: HostSessionController,
        to app: FrontApp,
        readOnly: Bool,
        options: Options = Options(),
        path: String? = nil
    ) {
        let desk = mac.ask.services.desktop
        guard !connected, desk.availableTarget(on: mac) == app, !desk.isBusy,
              !desk.draft.isRecording, mac.ask.task == nil else { return }
        let socket = path ?? DesktopTool.socket(host: Bundle.main.bundleIdentifier ?? "uk.co.comonad.vetro.host")
        let connection = UUID()
        let listener = AgentHookServer(path: socket, desktop: { [weak mac, weak self] tool, peer, client, reply in
            guard let self, let mac, !Task.isCancelled else { return }
            let result = await self.handle(tool, from: peer, reporting: client, in: connection, on: mac)
            if !Task.isCancelled { _ = reply.respond(result) }
        })
        guard listener.start() else {
            failed = true
            return
        }
        failed = false
        server = listener
        self.connection = connection
        front = app
        desktop = desk
        self.readOnly = readOnly || mac.ask.services.assistant.showOnly ||
            mac.ask.services.preferences.guideOnly(app.app.bundleID.value)
        self.options = options
        expiry = .now + .seconds(min(10, max(1, options.minutes)) * 60)
        timer = Task { [weak self, weak mac] in
            while await (try? Task.sleep(for: .milliseconds(200))) != nil {
                guard !Task.isCancelled, let self, let mac else { return }
                if !self.valid(on: mac) {
                    self.disconnect()
                    return
                }
                if let until = self.validUntil, until <= .now { self.clearTargets() }
            }
        }
    }

    func disconnect() {
        if pending != nil { desktop?.reset() }
        pending?.stop.set()
        pending = nil
        opening = nil
        sharedText = nil
        clearTargets()
        timer?.cancel()
        timer = nil
        server?.stop()
        server = nil
        connection = nil
        options = Options()
        front = nil
        peer = nil
        reportedClient = nil
        expiry = nil
    }

    func clearTargets() {
        drawing = nil
        references = [:]
        snapshot = nil
        validUntil = nil
    }

    func valid(on mac: HostSessionController) -> Bool {
        guard let front, let expiry, expiry > .now, let desktop, !Task.isCancelled,
              mac.ask.task == nil, let target = desktop.availableTarget(on: mac) else { return false }
        if target != front {
            return opening != nil && opening === pending && !readOnly && options.destinations
        }
        return readOnly || (!mac.ask.services.assistant.showOnly &&
            !mac.ask.services.preferences.guideOnly(front.app.bundleID.value))
    }

    func handle(
        _ call: DesktopTool,
        from identity: Data,
        reporting client: DesktopClient?,
        in connection: UUID,
        on mac: HostSessionController
    ) async -> String {
        guard connection == self.connection else { return Self.stopped }
        return await handle(call, from: identity, reporting: client, on: mac)
    }

    func handle(
        _ call: DesktopTool,
        from identity: Data,
        reporting client: DesktopClient? = nil,
        on mac: HostSessionController
    ) async -> String {
        guard valid(on: mac), !identity.isEmpty, options.client == nil || client == options.client,
              peer == nil || (identity == peer && reportedClient == client), let front, let desktop else {
            return Self.stopped
        }
        if call == .stop {
            if pending != nil { desktop.reset() }
            clearTargets()
            return "Cancellation requested."
        }
        guard pending == nil, desktop.phase == .idle, desktop.words.isEmpty, !desktop.draft.isRecording,
              desktop.remaining.isEmpty else { return "Stopped. Ask Vetro is busy." }
        if peer == nil {
            guard call.startsConnection else { return Self.stopped }
            peer = identity
            reportedClient = client
        }
        guard peer == identity, let text = description(of: call) else { return Self.stopped }
        if let permission = missingPermission(for: call) { return permission.refusal }
        let current = DesktopAsk.Request(front, words: text)
        pending = current
        defer {
            if pending === current {
                pending = nil
                opening = nil
                sharedText = nil
                if desktop.request === current || desktop.phase != .idle { desktop.reset() }
            }
        }
        desktop.beginLinked(current, on: mac)
        if mac.ask.services.panel.window != nil { mac.ask.services.panel.expand() }
        return await withTaskCancellationHandler {
            await prepare(call, request: current, on: mac)
            let reply = await waitForReview(current, desktop: desktop, on: mac)
            if Task.isCancelled, pending === current { clearTargets() }
            return reply
        } onCancel: { [stop = current.stop] in
            stop.set()
        }
    }

    private func waitForReview(
        _ current: DesktopAsk.Request,
        desktop: DesktopAsk,
        on mac: HostSessionController
    ) async -> String {
        while pending === current, valid(on: mac), current.deadline > .now {
            if let sharedText, desktop.request === current, !current.stop.isSet {
                mac.ask.services.preferences.activity.record(.tool, .sent)
                return sharedText
            }
            if case let .ended(result) = desktop.phase {
                return result == .done ? desktop.feedback?.message ?? "Step sent. Check again." : Self.stopped
            }
            guard desktop.request === current,
                  await (try? desktop.waits.watch(.milliseconds(50))) != nil else { break }
        }
        return Self.stopped
    }

    private func description(of call: DesktopTool) -> String? {
        let text: String
        switch call {
        case .look: text = "Share control names"
        case .inspect: text = "Review shared information"
        case .screenshot: text = "Review a window image"
        case .drag: text = "Review a drawing"
        case let .open(name): text = "Open " + name
        case .click, .type: text = "Review a step of the assistant"
        case let .scroll(down, _): text = down ? "Scroll down" : "Scroll up"
        case let .press(command): text = "Menu " + command
        case .stop: return nil
        }
        return text
    }

    private func prepare(_ call: DesktopTool, request: DesktopAsk.Request, on mac: HostSessionController) async {
        guard let desktop else { return }
        if case let .look(filter) = call {
            await preview(filter: filter, request: request, desktop: desktop, on: mac)
            return
        }
        if await prepareExtra(call, request: request, desktop: desktop, on: mac) { return }
        guard !readOnly, !mac.ask.services.assistant.showOnly else { return desktop.reset() }
        let targets = references
        let previous = snapshot
        let expires = validUntil
        clearTargets()
        switch call {
        case .scroll(_, nil):
            _ = await desktop.navigate(request, on: mac)
        case .press:
            await desktop.searchMenus(request, on: mac, direct: true)
        case let .type(id, _), let .click(id), let .scroll(_, .some(id)):
            guard let item = targets[id], let previous, let expires, expires > .now,
                  case let .read(look) = await mac.accessibilityReader.readScreen(request.front),
                  valid(on: mac), desktop.request === request, expires > .now,
                  look.matches(previous, control: item) else {
                if desktop.request === request { desktop.reset() }
                return
            }
            request.look = look
            await propose(call, on: item, in: look, request: request, mac: mac)
        case .look, .inspect, .open, .drag, .screenshot, .stop: desktop.reset()
        }
    }

    private func propose(
        _ call: DesktopTool,
        on item: ScreenControl,
        in look: ScreenLook,
        request: DesktopAsk.Request,
        mac: HostSessionController
    ) async {
        guard let desktop else { return }
        if case let .scroll(down, _) = call {
            await desktop.proposeScroll(down: down, near: item, in: look, request: request, on: mac)
        } else if case let .type(_, text) = call, item.kind == .field {
            desktop.phase = .review(item, .type(text), .exactName)
        } else if case .click = call, item.kind != .field,
                  !AskFinder.needsFinger(item, in: look.reading) {
            if item.kind == .onOffSwitch {
                guard let isOn = item.isOn else { return desktop.reset() }
                desktop.phase = .review(item, isOn ? .turnOff : .turnOn, .exactName)
            } else {
                desktop.phase = .review(item, .press, .exactName)
            }
        } else {
            desktop.reset()
        }
    }

    private func preview(
        filter: String, request: DesktopAsk.Request, desktop: DesktopAsk, on mac: HostSessionController
    ) async {
        clearTargets()
        guard case let .read(look) = await mac.accessibilityReader.readScreen(request.front),
              valid(on: mac), desktop.request === request, !look.reading.isQuestion else {
            if desktop.request === request { desktop.reset() }
            return
        }
        let matches = look.locatedControls.filter { filter.isEmpty || $0.name.localizedStandardContains(filter) }
        request.look = look
        desktop.phase = .share(Array(matches.prefix(40)))
    }

    func share(on mac: HostSessionController) async {
        guard let request = pending, let desktop, case let .share(items) = desktop.phase,
              let look = request.look, desktop.request === request, valid(on: mac) else { return }
        desktop.phase = .looking
        guard case let .read(now) = await mac.accessibilityReader.readScreen(request.front),
              desktop.request === request, valid(on: mac), !now.reading.isQuestion,
              items.allSatisfy({ now.matches(look, control: $0) }) else {
            if desktop.request === request { desktop.reset() }
            return
        }
        publish(items.map { DesktopWindowRow(name: $0.name, control: $0) }, look: now)
    }

    func publish(_ items: [DesktopWindowRow], look: ScreenLook) {
        var rows: [String] = []
        for item in items {
            if let control = item.control {
                let id = UUID()
                references[id] = control
                rows.append("[\(id.uuidString)] \(control.kind) \(control.name)")
            } else {
                rows.append("Text · " + item.name)
            }
        }
        snapshot = look
        validUntil = .now + .seconds(30)
        sharedText = rows.isEmpty ? "No matches." : rows.joined(separator: "\n")
    }
}
