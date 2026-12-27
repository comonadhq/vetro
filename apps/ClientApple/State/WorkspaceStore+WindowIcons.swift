import CoreProtocol
import Foundation
import ImageIO

struct WindowIcons {
    struct Request {
        let id = UUID()
        let host: String
        let token: UUID
        var bundles: [WindowIdentity: String]
    }

    var images: [String: [String: CGImage]] = [:]
    var pending: Request?

    func image(_ bundle: String?, on host: String?) -> CGImage? {
        guard let bundle, let host else { return nil }
        return images[host]?[bundle]
    }

    @concurrent
    static func decode(_ png: Data) async -> CGImage? {
        guard let shape = ClientImageShape(png, type: .png),
              shape.width == WindowIcon.side, shape.height == WindowIcon.side,
              let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete
        else { return nil }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              image.width == WindowIcon.side, image.height == WindowIcon.side else { return nil }
        return image
    }
}

extension WorkspaceStore {
    var windowIcons: WindowIcons {
        get { firstScreen.windowIcons }
        set { firstScreen.windowIcons = newValue }
    }

    private var canRequestIcons: Bool {
        connectionState.isConnected && negotiatedProtocolFeatures?.contains(.windowIcons) == true
            && !hidesWindowNames && !faceIDLockController.shouldBlockVideoFrames
    }

    func requestWindowIcons(_ windows: [WindowDescriptor]) {
        windowIcons.pending = nil
        guard canRequestIcons, let host = activeConnectedHostPublicKeyHex else { return }
        var bundles: [WindowIdentity: String] = [:]
        var order: [WindowIdentity] = []
        var apps: Set<String> = []
        var owners: Set<Int32> = []
        for window in windows where window.availability == .visible {
            guard let bundle = window.bundleID, !bundle.isEmpty, !apps.contains(bundle),
                  owners.insert(window.identity.ownerPID).inserted else { continue }
            apps.insert(bundle)
            if windowIcons.image(bundle, on: host) == nil {
                bundles[window.identity] = bundle
                order.append(window.identity)
            }
            if apps.count == WindowIconRequest.limit { break }
        }
        let recent = firstScreen.windows[host]?.all.compactMap(\.bundleID) ?? []
        let keep = apps.union(recent.prefix(WindowIconRequest.limit))
        windowIcons.images[host] = windowIcons.images[host]?.filter { keep.contains($0.key) }
        guard let request = try? WindowIconRequest(order) else { return }
        let pending = WindowIcons.Request(host: host, token: activeSessionToken, bundles: bundles)
        windowIcons.pending = pending
        let id = pending.id
        Task { @MainActor [weak self] in
            guard let self, self.wantsIcons(id) else { return }
            let sent = await self.sendControlMessage(.windows(.icons(requestID: id, request))) { [weak self] in
                self?.wantsIcons(id) == true
            }
            if !sent, self.windowIcons.pending?.id == id { self.windowIcons.pending = nil }
        }
    }

    private func wantsIcons(_ id: UUID) -> Bool {
        guard let request = windowIcons.pending else { return false }
        return request.id == id && request.token == activeSessionToken
            && request.host == activeConnectedHostPublicKeyHex && canRequestIcons
    }

    func receiveWindowIcon(_ icon: WindowIcon, for id: UUID) async {
        guard wantsIcons(id), let host = windowIcons.pending?.host,
              let bundle = windowIcons.pending?.bundles.removeValue(forKey: icon.window) else { return }
        let image = await WindowIcons.decode(icon.png)
        guard wantsIcons(id) else { return }
        if let image {
            windowIcons.images[host, default: [:]][bundle] = image
        }
        if windowIcons.pending?.bundles.isEmpty == true { windowIcons.pending = nil }
    }
}
