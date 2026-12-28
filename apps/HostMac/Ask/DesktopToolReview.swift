import AccessibilityReader
import AgentHook
import AppKit
import AskEngine
import CoreProtocol

enum DesktopToolPreview: Equatable {
    case textConsent(String)
    case windowConsent(String)
    case window([DesktopWindowRow])
    case imageConsent
    case image(Data)
    case lines(String, [String])
    case canvas(String, CGRect)
    case stroke(CGRect, [CGPoint])
}

extension DesktopLink {
    func prepareExtra(
        _ call: DesktopTool, request: DesktopAsk.Request, desktop: DesktopAsk, on mac: HostSessionController
    ) async -> Bool {
        switch call {
        case let .inspect(filter, scope):
            clearTargets()
            await inspect(scope, filter: filter, request: request, desktop: desktop, on: mac)
        case .screenshot:
            clearTargets()
            guard options.images, mac.screenRecordingChecker.isScreenRecordingGranted() else {
                desktop.reset()
                return true
            }
            desktop.phase = .tool(.imageConsent)
        case let .open(name):
            clearTargets()
            proposeOpen(name, request: request, desktop: desktop, on: mac)
        case let .drag(id, points):
            let target = drawing
            let until = validUntil
            clearTargets()
            guard !readOnly, options.drawing, let target, target.id == id, let until, until > .now,
                  let path = target.canvas.stroke(percentages: points) else {
                desktop.reset()
                return true
            }
            request.canvas = target.canvas
            desktop.phase = .tool(.stroke(target.canvas.frame, path))
        default: return false
        }
        return true
    }

    private func proposeOpen(
        _ name: String, request: DesktopAsk.Request, desktop: DesktopAsk, on mac: HostSessionController
    ) {
        guard !readOnly, options.destinations else { return desktop.reset() }
        let settings = mac.ask.services.preferences
        if name.lowercased().hasPrefix("https://") {
            guard let site = DesktopSite.resolve(request.words, from: request.front),
                  settings.permits(site.bundle) else { return desktop.reset() }
            desktop.phase = .site(site)
        } else {
            guard !name.contains("/"), !name.contains(":"),
                  case let .destination(app) = mac.ask.services.applications.resolve(
                      request.words,
                      from: request.front
                  ),
                  app.name.localizedCaseInsensitiveCompare(name) == .orderedSame,
                  settings.permits(app.identifier) else { return desktop.reset() }
            desktop.phase = .bringForward(app)
        }
    }

    private func inspect(
        _ scope: DesktopTool.Scope,
        filter: String,
        request: DesktopAsk.Request,
        desktop: DesktopAsk,
        on mac: HostSessionController
    ) async {
        switch scope {
        case .window: desktop.phase = .tool(.windowConsent(filter))
        case .text: desktop.phase = .tool(.textConsent(filter))
        case .menus:
            guard let query = try? MenuSearchText(filter),
                  case let .matches(matches) = await request.lookup(query, exact: false, on: mac),
                  desktop.request === request, valid(on: mac) else { return abandon(request) }
            let lines = matches.rows.prefix(25).map { $0.command.fullPath + ($0.isAvailable ? "" : " (unavailable)") }
            desktop.phase = .tool(.lines("Menu commands", lines))
        case .drawings:
            guard !readOnly, options.drawing,
                  let scan = await mac.accessibilityReader.inspectWindow(
                      request.front, readingText: false, while: request.permission(on: mac)
                  ), let canvas = scan.canvas, filter.isEmpty || canvas.name.localizedStandardContains(filter),
                  desktop.request === request, valid(on: mac) else { return abandon(request) }
            request.canvas = canvas
            desktop.phase = .tool(.canvas(canvas.name, canvas.frame))
        }
    }

    private func abandon(_ request: DesktopAsk.Request) {
        if desktop?.request === request { desktop?.reset() }
    }

    func reviewExtra(on mac: HostSessionController) async {
        guard let desktop, let request = pending, case let .tool(preview) = desktop.phase,
              desktop.request === request, valid(on: mac), desktop.canContinue(request, on: mac) else { return }
        desktop.phase = .looking
        switch preview {
        case let .windowConsent(query):
            await previewWindow(query, request: request, desktop: desktop, on: mac)
        case let .window(items):
            await shareWindow(items, request: request, desktop: desktop, on: mac)
        case let .textConsent(query):
            await readForTool(query: query, request: request, desktop: desktop, on: mac)
        case .imageConsent:
            await readForTool(query: nil, request: request, desktop: desktop, on: mac)
        case let .lines(_, lines):
            await shareRows(lines, request: request, desktop: desktop, on: mac)
        case let .image(data):
            guard let inspection = request.inspection, options.images, request.permission(on: mac, image: true)(),
                  let current = await mac.accessibilityReader.inspectWindow(
                      request.front, readingText: true, while: request.permission(on: mac, image: true)
                  ), current.sameWindow(as: inspection), current.imageArea != nil,
                  current.visible == inspection.visible,
                  desktop.request === request, valid(on: mac) else { return abandon(request) }
            sharedText = data.base64EncodedString()
        case .canvas:
            guard let canvas = request.canvas, options.drawing, !readOnly else { return abandon(request) }
            let id = UUID()
            drawing = (id, canvas)
            validUntil = .now + .seconds(30)
            sharedText = "[\(id.uuidString)] \(canvas.name). Use percentages from the upper left."
        case let .stroke(frame, path):
            await draw(path, in: frame, request: request, desktop: desktop, on: mac)
        }
    }

    private func shareRows(
        _ lines: [String], request: DesktopAsk.Request, desktop: DesktopAsk, on mac: HostSessionController
    ) async {
        if let inspection = request.inspection {
            guard let current = await mac.accessibilityReader.inspectWindow(
                      request.front, readingText: true, while: request.permission(on: mac)
                  ), current.sameWindow(as: inspection), current.visible == inspection.visible,
                  desktop.request === request, valid(on: mac) else { return abandon(request) }
        }
        sharedText = lines.isEmpty ? "No matches." : lines.joined(separator: "\n")
    }

    private func readForTool(
        query: String?, request: DesktopAsk.Request, desktop: DesktopAsk, on mac: HostSessionController
    ) async {
        let valid = request.permission(on: mac, image: query == nil)
        guard let scan = await mac.accessibilityReader.inspectWindow(request.front, readingText: true, while: valid),
              desktop.request === request, self.valid(on: mac), valid() else { return abandon(request) }
        request.inspection = scan
        if let query {
            let rows = DesktopReading(scan.visible, image: false, partial: !scan.complete).rows
            let lines = rows.map(\.text).filter { text in
                (query.isEmpty || text.localizedStandardContains(query)) && text.utf8.count <= 512 &&
                    !text.unicodeScalars
                    .contains { $0.properties.isBidiControl || $0.properties.generalCategory == .control }
            }
            desktop.phase = .tool(.lines("Visible text", Array(lines.prefix(24))))
        } else {
            guard options.images, let frame = scan.imageArea,
                  let image = await capture(frame, request.front, valid),
                  let data = Self.thumbnail(image), desktop.request === request, self.valid(on: mac), valid(),
                  await Task.detached(operation: { scan.isCurrent(while: valid) }).value,
                  desktop.request === request, self.valid(on: mac) else { return abandon(request) }
            desktop.phase = .tool(.image(data))
        }
    }

    static func thumbnail(_ image: CGImage) -> Data? {
        let bitmap = NSBitmapImageRep(cgImage: image)
        for quality in [0.82, 0.62, 0.42, 0.25] {
            if let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]),
               data.count <= 44000,
               AgentHookFrame.encode(.init(folder: "result", command: data.base64EncodedString())) != nil {
                return data
            }
        }
        return nil
    }

    private func draw(
        _ path: [CGPoint],
        in frame: CGRect,
        request: DesktopAsk.Request,
        desktop: DesktopAsk,
        on mac: HostSessionController
    ) async {
        let valid = request.permission(on: mac)
        guard let expected = request.canvas, !readOnly, options.drawing,
              let scan = await mac.accessibilityReader.inspectWindow(request.front, readingText: false, while: valid),
              let canvas = scan.canvas, canvas.sameTarget(as: expected), canvas.frame == frame,
              desktop.request === request, self.valid(on: mac), !mac.ask.services.assistant.showOnly,
              Self.clearOfPanels(path), NSEvent.pressedMouseButtons == 0 else { return abandon(request) }
        desktop.phase = .acting
        let end = await mac.inputEngine.drawLocalStroke(
            path, in: request.front.app.bundleID.value, while: valid, contains: { canvas.contains($0, while: valid) }
        )
        guard desktop.request === request else { return }
        mac.ask.services.preferences.activity.record(.drawing, end == .done ? .sent : .check)
        desktop.finish(end)
    }

    private static func clearOfPanels(_ path: [CGPoint]) -> Bool {
        guard let top = NSScreen.screens.first?.frame.maxY else { return false }
        let panels = NSApp.windows.filter { $0.isVisible && !$0.ignoresMouseEvents }.map(\.frame)
        return path.allSatisfy { point in
            let screen = CGPoint(x: point.x, y: top - point.y)
            return NSScreen.screens.contains { $0.visibleFrame.contains(screen) } &&
                !panels.contains { $0.insetBy(dx: -4, dy: -4).contains(screen) }
        }
    }
}

struct DesktopWindowRow: Equatable {
    let name: String
    let control: ScreenControl?

    static func sorted(_ scan: WindowInspection, _ look: ScreenLook, filter: String) -> [Self] {
        let rows = DesktopReading(scan.visible, image: false, partial: !scan.complete).rows
        var items = rows.map { ($0.box, Self(name: $0.text, control: nil)) }
        for item in look.locatedControls {
            if let frame = look.frame(of: item) { items.append((frame, Self(name: item.name, control: item))) }
        }
        let matches = items.filter { _, row in
            (filter.isEmpty || row.name.localizedStandardContains(filter)) && row.name.utf8.count <= 512
                && !row.name.unicodeScalars
                .contains { $0.properties.isBidiControl || $0.properties.generalCategory == .control }
        }
        return matches.sorted {
            if $0.0.midY == $1.0.midY { return $0.0.minX < $1.0.minX }
            return $0.0.midY < $1.0.midY
        }.prefix(40).map(\.1)
    }
}

extension DesktopLink {
    private func previewWindow(
        _ query: String, request: DesktopAsk.Request, desktop: DesktopAsk, on mac: HostSessionController
    ) async {
        let valid = request.permission(on: mac)
        guard let scan = await mac.accessibilityReader.inspectWindow(request.front, readingText: true, while: valid),
              desktop.request === request, self.valid(on: mac), valid(),
              case let .read(look) = await mac.accessibilityReader.readScreen(request.front),
              !look.reading.isQuestion, desktop.request === request, self.valid(on: mac), valid(),
              await Task.detached(operation: { scan.isCurrent(while: valid) }).value, desktop.request === request
        else { return abandon(request) }
        request.inspection = scan
        request.look = look
        desktop.phase = .tool(.window(DesktopWindowRow.sorted(scan, look, filter: query)))
    }

    private func shareWindow(
        _ items: [DesktopWindowRow], request: DesktopAsk.Request, desktop: DesktopAsk, on mac: HostSessionController
    ) async {
        let valid = request.permission(on: mac)
        guard let scan = request.inspection, let previous = request.look,
              let now = await mac.accessibilityReader.inspectWindow(request.front, readingText: true, while: valid),
              now.sameWindow(as: scan), now.visible == scan.visible, desktop.request === request, valid(),
              case let .read(look) = await mac.accessibilityReader.readScreen(request.front),
              !look.reading.isQuestion, items.compactMap(\.control).allSatisfy({ look.matches(previous, control: $0) }),
              desktop.request === request, self.valid(on: mac), valid() else { return abandon(request) }
        publish(items, look: look)
    }
}
