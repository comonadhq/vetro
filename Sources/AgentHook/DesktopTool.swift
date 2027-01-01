import CoreGraphics
import Darwin
import Foundation
import Security

public enum DesktopTool: Equatable, Sendable {
    case look(String)
    case inspect(String, Scope)
    case open(String)
    case screenshot
    case drag(UUID, [CGPoint])

    public enum Scope: String, Sendable { case text, menus, drawings, window }
    case click(UUID)
    case type(UUID, String)
    case scroll(down: Bool, target: UUID? = nil)
    case press(String)
    case stop

    public var onlyReads: Bool {
        switch self {
        case .look, .inspect, .screenshot, .stop: true
        case .click, .type, .scroll, .press, .drag, .open: false
        }
    }

    public var startsConnection: Bool {
        switch self {
        case .look, .inspect, .screenshot, .open: true
        case .click, .type, .scroll, .press, .drag, .stop: false
        }
    }

    public static let commands = [
        "Find", "Find Next", "Find Previous", "New Tab", "Show Next Tab", "Show Previous Tab",
        "Back", "Go Forward", "Zoom In", "Zoom Out", "Show Sidebar", "Hide Sidebar", "New Window",
        "Zoom to Fit", "Actual Size", "First Page", "Last Page", "Next Page", "Previous Page",
        "Enter Full Screen", "Exit Full Screen", "Reload Page", "Show Details", "Hide Details"
    ]

    public init?(request: AgentHookRequest) {
        guard let data = request.command.data(using: .utf8),
              let fields = try? JSONDecoder().decode([String: String].self, from: data),
              fields.values.allSatisfy({ text in
                  text.utf8.count <= 512 && text.unicodeScalars.allSatisfy {
                      !$0.properties.isBidiControl && $0.properties.generalCategory != .control
                  }
              }),
              let call = Self.parse(request.folder, fields) else { return nil }
        self = call
    }

    private static func parse(_ name: String, _ fields: [String: String]) -> Self? {
        let target = fields["target"].flatMap(UUID.init(uuidString:))
        let keys = Set(fields.keys)
        switch name {
        case "look" where keys.isSubset(of: ["find"]):
            return .look(fields["find"] ?? "")
        case "click" where keys == ["target"]:
            guard let target else { return nil }
            return .click(target)
        case "type" where keys == ["target", "text"]:
            guard let target, let text = fields["text"], !text.isEmpty else { return nil }
            return .type(target, text)
        case "scroll" where keys.isSubset(of: ["direction", "target"]):
            guard let value = fields["direction"], ["up", "down"].contains(value),
                  !keys.contains("target") || target != nil else { return nil }
            return .scroll(down: value == "down", target: target)
        case "press" where keys == ["command"]:
            guard let title = fields["command"], Self.commands.contains(title) else { return nil }
            return .press(title)
        case "stop" where fields.isEmpty: return .stop
        default: return extra(name, fields)
        }
    }

    private static func extra(_ name: String, _ fields: [String: String]) -> Self? {
        let keys = Set(fields.keys)
        switch name {
        case "look" where keys.isSubset(of: ["find", "include"]):
            guard let scope = fields["include"].flatMap(Scope.init(rawValue:)) else { return nil }
            let query = fields["find"] ?? ""
            guard scope != .menus || !query.isEmpty else { return nil }
            return .inspect(query, scope)
        case "open" where keys == ["destination"]:
            guard let value = fields["destination"], !value.isEmpty,
                  value.trimmingCharacters(in: .whitespaces) == value else { return nil }
            return .open(value)
        case "screenshot" where keys.isEmpty: return .screenshot
        case "drag" where keys == ["target", "path"]:
            guard let target = fields["target"].flatMap(UUID.init(uuidString:)), let path = fields["path"] else {
                return nil
            }
            var points: [CGPoint] = []
            for part in path.components(separatedBy: " ") {
                guard let pair = part.wholeMatch(of: /([0-9]{1,3}),([0-9]{1,3})/),
                      let x = Int(pair.1), let y = Int(pair.2), (1 ... 99).contains(x), (1 ... 99).contains(y) else {
                    return nil
                }
                points.append(CGPoint(x: x, y: y))
            }
            guard (2 ... 24).contains(points.count) else { return nil }
            return .drag(target, points)
        default: return nil
        }
    }

    public static func socket(host: String) -> String {
        let directory = (AgentHookPlace.socket(host: host) as NSString).deletingLastPathComponent
        return directory + "/desktop.sock"
    }
}

extension DesktopExchange {
    private static let connectTime = Duration.seconds(120)

    func reach(_ path: String, within time: Duration) -> UnixSocket? {
        let end = ContinuousClock.now + time
        while !cancelled, let peer = UnixSocket.make() {
            if peer.connect(to: path) { return peer }
            peer.close()
            guard ContinuousClock.now < end else { return nil }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    func call(_ request: AgentHookRequest, at path: String) -> String? {
        let time = DesktopTool(request: request)?.startsConnection == true ? Self.connectTime : .zero
        guard let frame = AgentHookFrame.encode(request), let peer = reach(path, within: time) else { return nil }
        defer {
            detach()
            peer.close()
        }
        guard attach(peer), peer.verifiedPeer(helper: false) != nil, peer.write(frame),
              let header = peer.read(5, within: .seconds(145)),
              let size = AgentHookFrame.bodyLength(header: header),
              let body = peer.read(size, within: .seconds(4)),
              let response = AgentHookFrame.decode(body: body), response.folder == "result" else { return nil }
        return response.command
    }
}

extension UnixSocket {
    func verifiedPeer(helper: Bool) -> Data? {
        guard isFromSameUser else { return nil }
        var token = audit_token_t()
        var count = socklen_t(MemoryLayout.size(ofValue: token))
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &count) == 0,
              count == MemoryLayout.size(ofValue: token) else { return nil }
        let audit = withUnsafeBytes(of: token) { Data($0) }
        let attributes = [kSecGuestAttributeAudit: audit] as CFDictionary
        var code: SecCode?
        var rule: SecRequirement?
        let bundle = helper ? "uk.co.comonad.vetro.host.ask" : "uk.co.comonad.vetro.host"
        let requirement = "anchor apple generic and certificate leaf[subject.OU] = \"2NXKTJVY86\" "
            + "and identifier \"\(bundle)\""
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule,
              SecCodeCheckValidity(code, [], rule) == errSecSuccess else { return nil }
        return audit
    }
}
