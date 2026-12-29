import CoreGraphics
import CoreProtocol
import Foundation

struct MacIcons {
    var images: [String: CGImage] = [:]
    var pendingSession: UUID?

    static func file(for key: String) -> URL {
        let id = WidgetHostSnapshot.stableHostID(forPublicKeyHex: key)
        return URL.cachesDirectory.appendingPathComponent("mac-\(id.uuidString).png")
    }

    @concurrent
    static func read(_ key: String) async -> CGImage? {
        guard let data = try? Data(contentsOf: file(for: key)),
              let icon = try? MacHardwareIcon(png: data) else { return nil }
        return await WindowIcons.decode(icon.png, side: MacHardwareIcon.side)
    }

    mutating func forget(_ key: String) {
        images[key] = nil
        try? FileManager.default.removeItem(at: Self.file(for: key))
    }
}

extension WorkspaceStore {
    func restoreMacIcons() async {
        for host in pairedHosts {
            let key = host.publicKeyHex
            guard let image = await MacIcons.read(key), firstScreen.macIcons.images[key] == nil,
                  pairedHosts.contains(where: { $0.publicKeyHex == key }) else { continue }
            firstScreen.macIcons.images[key] = image
        }
    }

    func requestMacIcon(token: UUID) async {
        guard let key = activeConnectedHostPublicKeyHex, firstScreen.macIcons.images[key] == nil,
              canSaveIcon(for: key, token: token) else { return }
        firstScreen.macIcons.pendingSession = token
        let sent = await sendControlMessage(.device(.requestMacHardwareIcon)) { [weak self] in
            self?.canSaveIcon(for: key, token: token) == true
        }
        if !sent, firstScreen.macIcons.pendingSession == token {
            firstScreen.macIcons.pendingSession = nil
        }
    }

    func receiveMacIcon(_ icon: MacHardwareIcon) {
        guard let token = firstScreen.macIcons.pendingSession, let key = activeConnectedHostPublicKeyHex,
              canSaveIcon(for: key, token: token) else { return }
        firstScreen.macIcons.pendingSession = nil
        Task { @MainActor [weak self] in
            guard let image = await WindowIcons.decode(icon.png, side: MacHardwareIcon.side),
                  let self, self.canSaveIcon(for: key, token: token) else { return }
            self.firstScreen.macIcons.images[key] = image
            try? icon.png.write(to: MacIcons.file(for: key), options: [.atomic, .completeFileProtection])
        }
    }

    private func canSaveIcon(for key: String, token: UUID) -> Bool {
        activeSessionToken == token && activeConnectedHostPublicKeyHex == key && connectionState.isConnected
            && negotiatedProtocolFeatures?.contains(.macHardwareIcon) == true
            && !faceIDLockController.shouldBlockVideoFrames && pairedHosts.contains { $0.publicKeyHex == key }
    }
}
