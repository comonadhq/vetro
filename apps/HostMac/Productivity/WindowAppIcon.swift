import AppKit
import CoreProtocol
import ImageIO
import NetworkAdapters
import UniformTypeIdentifiers

enum WindowAppIcon {
    @MainActor
    static func source(for window: WindowDescriptor) -> CGImage? {
        guard window.availability == .visible, let bundleID = window.bundleID else { return nil }
        return source(processID: window.identity.ownerPID, bundleID: bundleID)
    }

    @MainActor
    static func source(processID: Int32, bundleID: String) -> CGImage? {
        guard !bundleID.isEmpty, let app = NSRunningApplication(processIdentifier: processID),
              app.bundleIdentifier == bundleID,
              let url = app.bundleURL, !app.isTerminated else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        var frame = CGRect(x: 0, y: 0, width: WindowIcon.side, height: WindowIcon.side)
        return image.cgImage(forProposedRect: &frame, context: nil, hints: nil)
    }

    @concurrent
    static func render(_ source: CGImage, for window: WindowIdentity) async -> WindowIcon? {
        guard let png = await MacIconRenderer.png(source, side: WindowIcon.side) else { return nil }
        return try? WindowIcon(window: window, png: png)
    }
}

enum MacIconRenderer {
    @MainActor
    static func computer() async -> MacHardwareIcon? {
        guard let icon = NSImage(named: NSImage.computerName), !icon.isTemplate else { return nil }
        let side = MacHardwareIcon.side
        var frame = CGRect(x: 0, y: 0, width: side, height: side)
        guard let image = icon.cgImage(forProposedRect: &frame, context: nil, hints: nil),
              let bytes = await png(image, side: side) else { return nil }
        return try? MacHardwareIcon(png: bytes)
    }

    @concurrent
    static func png(_ source: CGImage, side: Int) async -> Data? {
        guard let color = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: side,
                  height: side,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: color,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        let data = NSMutableData()
        guard let icon = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, icon, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

extension HostSessionController {
    func sendWindowIcons(
        _ request: WindowIconRequest,
        to id: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        let allowed = makeWindowListSendAuthorization()
        for key in request.windows {
            guard activeSessionID == sessionID, activeSessionWelcomeSent, !Task.isCancelled,
                  surfaceState.windowCatalogRevision.current == key.catalogRevision,
                  windowListBlock == nil, allowed.isAuthorized() else { return }
            guard let descriptor = surfaceState.advertisedWindows[key]?.descriptor,
                  let image = WindowAppIcon.source(for: descriptor),
                  let icon = await WindowAppIcon.render(image, for: key) else { continue }
            let message = ControlMessage.windows(.icon(requestID: id, icon))
            guard activeSessionID == sessionID, surfaceState.advertisedWindows[key]?.descriptor == descriptor,
                  surfaceState.windowCatalogRevision.current == key.catalogRevision, windowListBlock == nil,
                  let frame = try? WireFrame(channel: .control, payload: message.encode()),
                  await (try? host.sendFrameIfAuthorized(frame, forSession: sessionID, authorization: allowed)) == true
            else { return }
        }
    }
}
