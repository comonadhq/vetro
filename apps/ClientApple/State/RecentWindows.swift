import CoreProtocol
import Foundation

struct WindowKey: Hashable, Sendable {
    let windowID: UInt32
    let ownerPID: Int32
}

extension WindowIdentity {
    var key: WindowKey {
        WindowKey(windowID: windowID, ownerPID: ownerPID)
    }
}

struct RecentWindow: Equatable, Identifiable, Sendable {
    let id: WindowKey
    let title: String
    let appName: String
    let bundleID: String?

    init(_ window: WindowDescriptor) {
        id = window.identity.key
        title = window.title
        appName = window.applicationName
        bundleID = window.bundleID
    }
}

extension RecentWindow {
    var shownTitle: String {
        title.isEmpty ? appName : title
    }

    func subtitle(on host: String? = nil) -> String? {
        let app = shownTitle == appName ? nil : appName
        if let host {
            return app.map { "\(host) · \($0)" } ?? host
        }
        return app
    }
}

struct RecentWindows: Equatable, Sendable {
    static let freshSeconds: Int64 = 300
    static let shownCount = 4

    let all: [RecentWindow]
    let frontApp: String?
    var atUnixSeconds: Int64

    func isFresh(at now: Int64) -> Bool {
        now - atUnixSeconds < Self.freshSeconds
    }

    var shown: [RecentWindow] {
        let apps = all.reduce(into: [String]()) { names, window in
            if !names.contains(window.appName) {
                names.append(window.appName)
            }
        }
        let front = all.first { $0.bundleID != nil && $0.bundleID == frontApp }?.appName
        let order = apps.filter { $0 == front } + apps.filter { $0 != front }
        let first = order.compactMap { name in all.first { $0.appName == name } }.prefix(Self.shownCount)
        let extra = all.filter { !first.contains($0) }.prefix(Self.shownCount - first.count)
        let picked = first + extra
        return order.flatMap { name in picked.filter { $0.appName == name } }
    }
}
