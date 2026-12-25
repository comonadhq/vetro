import Foundation

public enum AgentHookSettingsProblem: Error, Equatable, Sendable {
    case notReadable
    case repeatedKey
}

public struct AgentHookSettings: Equatable, Sendable {
    public static let helperPath = "/Contents/Helpers/VetroAsk"
    public static let timeoutSeconds = 150
    private static let hooks = "hooks"
    private static let event = "PermissionRequest"
    private static let matcher = "Bash|Monitor"

    public let data: Data
    private let root: JSONNode

    public init(_ data: Data) throws(AgentHookSettingsProblem) {
        guard let root = JSONOutline.read(data) else {
            throw .notReadable
        }
        let hooks = root.value(for: Self.hooks)
        guard Self.hasOne(Self.hooks, in: root), hooks.map({ Self.hasOne(Self.event, in: $0) }) ?? true else {
            throw .repeatedKey
        }
        guard hooks.map(Self.isObject) ?? true, hooks?.value(for: Self.event).map(Self.isArray) ?? true else {
            throw .notReadable
        }
        self.data = data
        self.root = root
    }

    public static func == (first: Self, second: Self) -> Bool {
        first.data == second.data
    }

    public func isOn(helper: String) -> Bool {
        groups.contains { group in
            group.value.value(for: "matcher")?.text == Self.matcher
                && Self.ownHooks(of: group.value).contains { Self.command(of: $0) == helper }
        }
    }

    public func turningOn(helper: String) throws(AgentHookSettingsProblem) -> Self {
        let clean = try turningOff()
        let group = Self.group(helper: helper)
        guard let hooks = clean.root.value(for: Self.hooks) else {
            return try clean.appending(
                "\"\(Self.hooks)\": {\n    \(Self.eventEntry(group))\n  }",
                to: clean.root,
                depth: 1
            )
        }
        guard let event = hooks.value(for: Self.event) else {
            return try clean.appending(Self.eventEntry(group), to: hooks, depth: 2)
        }
        return try clean.appending(group, to: event, depth: 3)
    }

    public func turningOff() throws(AgentHookSettingsProblem) -> Self {
        guard let own = ownPart else {
            return self
        }
        return try removing(own.member, from: own.container).turningOff()
    }

    public func ownTexts() throws(AgentHookSettingsProblem) -> [String] {
        guard let own = ownPart else {
            return []
        }
        let text = String(bytes: Array(data)[own.member.range], encoding: .utf8) ?? ""
        return try [text] + removing(own.member, from: own.container).ownTexts()
    }

    private var ownPart: (member: JSONMember, container: JSONNode)? {
        guard let group = groups.first(where: { !Self.ownHooks(of: $0.value).isEmpty }),
              let own = Self.ownHooks(of: group.value).first,
              let list = group.value.value(for: Self.hooks),
              let hooks = root.value(for: Self.hooks),
              let event = hooks.value(for: Self.event)
        else {
            return nil
        }
        if list.members.count > 1 {
            return (own, list)
        }
        if event.members.count > 1 {
            return (group, event)
        }
        let (key, container) = hooks.members.count > 1 ? (Self.event, hooks) : (Self.hooks, root)
        return container.members.first { $0.key == key }.map { ($0, container) }
    }

    private var groups: [JSONMember] {
        root.value(for: Self.hooks)?.value(for: Self.event)?.members ?? []
    }

    private static func ownHooks(of group: JSONNode) -> [JSONMember] {
        (group.value(for: hooks)?.members ?? []).filter { command(of: $0).hasSuffix(helperPath) }
    }

    private static func command(of hook: JSONMember) -> String {
        hook.value.value(for: "command")?.text ?? ""
    }

    private static func eventEntry(_ group: String) -> String {
        "\"\(event)\": [\n      \(group)\n    ]"
    }

    private static func group(helper: String) -> String {
        let path = helper.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "{ \"matcher\": \"\(matcher)\", \"hooks\": [{ \"type\": \"command\", \"command\": \"\(path)\", "
            + "\"args\": [], \"timeout\": \(timeoutSeconds) }] }"
    }

    private static func hasOne(_ key: String, in node: JSONNode) -> Bool {
        node.members.count { $0.key == key } <= 1
    }

    private static func isObject(_ node: JSONNode) -> Bool {
        if case .object = node.kind { true } else { false }
    }

    private static func isArray(_ node: JSONNode) -> Bool {
        if case .array = node.kind { true } else { false }
    }

    private func appending(
        _ text: String,
        to container: JSONNode,
        depth: Int
    ) throws(AgentHookSettingsProblem) -> Self {
        let indent = String(repeating: "  ", count: depth)
        guard let last = container.members.last else {
            let inside = "\n\(indent)\(text)\n\(indent.dropLast(2))"
            return try replacing(container.range.lowerBound + 1 ..< container.range.upperBound - 1, with: inside)
        }
        let end = last.range.upperBound
        return try replacing(end ..< end, with: ",\n\(indent)\(text)")
    }

    private func removing(
        _ member: JSONMember,
        from container: JSONNode
    ) throws(AgentHookSettingsProblem) -> Self {
        let others = container.members
        if let before = others.last(where: { $0.range.upperBound <= member.range.lowerBound }) {
            return try replacing(before.range.upperBound ..< member.range.upperBound, with: "")
        }
        if let after = others.first(where: { $0.range.lowerBound >= member.range.upperBound }) {
            return try replacing(member.range.lowerBound ..< after.range.lowerBound, with: "")
        }
        return try replacing(container.range.lowerBound + 1 ..< container.range.upperBound - 1, with: "")
    }

    private func replacing(_ range: Range<Int>, with text: String) throws(AgentHookSettingsProblem) -> Self {
        var bytes = Array(data)
        bytes.replaceSubrange(range, with: Array(text.utf8))
        return try Self(Data(bytes))
    }
}
