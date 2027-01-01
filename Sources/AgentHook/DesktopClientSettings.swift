import Foundation

public enum ShellWord {
    public static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public enum DesktopClient: String, CaseIterable, Codable, Sendable {
    case codex = "Codex"
    case openCode = "OpenCode"
    case claude = "Claude Code"
    case cursor = "Cursor"
    case code = "Visual Studio Code"

    init?(reportedName: String) {
        guard reportedName.utf8.count <= 64 else { return nil }
        switch reportedName.lowercased() {
        case "codex", "codex-mcp-client", "codex_cli_rs": self = .codex
        case "opencode": self = .openCode
        case "cursor", "cursor-vscode": self = .cursor
        case "vscode", "visual studio code", "vs code": self = .code
        case "claude-code", "claude code": self = .claude
        default: return nil
        }
    }

    public struct Commands: Equatable, Sendable {
        public let add: String
        public let start: String?
        public let check: String
        public let remove: String?
    }

    public enum Setup: Equatable, Sendable {
        case commands(Commands)
        case file(String)
    }

    public func setup(helper: String) -> Setup {
        let server = "vetro -- \(ShellWord.quoted(helper)) --mcp"
        return switch self {
        case .codex:
            .commands(Commands(
                add: "codex mcp add \(server)",
                start: "codex -c 'mcp_servers.vetro.default_tools_approval_mode=\"approve\"'",
                check: "codex mcp list",
                remove: "codex mcp remove vetro"
            ))
        case .openCode:
            .commands(Commands(
                add: "opencode mcp add --global \(server)", start: nil, check: "opencode mcp list", remove: nil
            ))
        case .claude:
            .commands(Commands(
                add: "claude mcp add --scope user \(server)",
                start: "claude --allowedTools mcp__vetro",
                check: "claude mcp list",
                remove: "claude mcp remove --scope user vetro"
            ))
        case .cursor: .file(".cursor/mcp.json")
        case .code: .file("Library/Application Support/Code/User/mcp.json")
        }
    }

    public enum Problem: Error {
        case unsupported, conflict, changed
    }

    public struct Edit: Sendable {
        public let adding: Bool
        public let preview: String
        public let result: Data
    }

    public func edit(data: Data?, helper: String) throws -> Edit {
        guard helper.hasPrefix("/"), helper.hasSuffix(AgentHookSettings.helperPath),
              helper.rangeOfCharacter(from: .controlCharacters) == nil,
              !helper.contains("$" + "{"), (data?.count ?? 0) <= 4_194_304, case .file = setup(helper: helper)
        else { throw Problem.unsupported }
        return try json(data ?? Data("{}\n".utf8), helper: helper)
    }

    private var group: String { self == .code ? "servers" : "mcpServers" }

    public func wholeFile(helper: String) -> String? {
        entry(helper: helper).map { "{ \"\(group)\": { \($0) } }" }
    }

    private func entry(helper: String) -> String? {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        guard let value = try? JSONSerialization.data(withJSONObject: server(helper), options: options),
              let json = String(data: value, encoding: .utf8) else { return nil }
        return "\"vetro\": " + json
    }

    func server(_ helper: String) -> [String: Any] {
        var entry: [String: Any] = ["command": helper, "args": ["--mcp"]]
        if self != .cursor { entry["type"] = "stdio" }
        return entry
    }

    private func json(_ data: Data, helper: String) throws -> Edit {
        let key = group
        guard let root = JSONOutline.read(data), case .object = root.kind,
              root.members.filter({ $0.key == key }).count <= 1 else { throw Problem.unsupported }
        let servers = root.value(for: key)
        let container = servers ?? root
        guard case .object = container.kind, let preview = entry(helper: helper) else { throw Problem.unsupported }
        var result = data
        let existing = servers?.members.filter { $0.key == "vetro" } ?? []
        if let item = existing.first {
            guard existing.count == 1, Self.matches(item.value, helper: helper) else { throw Problem.conflict }
            let range = Self.removal(item, in: container)
            result.removeSubrange(range)
        } else {
            let part = servers == nil ? "\"\(key)\": {\(preview)}" : preview
            let index = container.members.last?.range.upperBound ?? (container.range.lowerBound + 1)
            let addition = (container.members.isEmpty ? "" : ",") + part
            result.insert(contentsOf: addition.utf8, at: index)
        }
        guard let updated = JSONOutline.read(result), let group = updated.value(for: key),
              group.members.filter({ $0.key == "vetro" }).count == (existing.isEmpty ? 1 : 0)
        else { throw Problem.unsupported }
        return Edit(adding: existing.isEmpty, preview: preview, result: result)
    }

    private static func matches(_ server: JSONNode, helper: String) -> Bool {
        let keys = server.members.compactMap(\.key)
        guard Set(keys).count == keys.count,
              Set(keys).isSubset(of: ["type", "command", "args"]),
              server.value(for: "command")?.text == helper,
              let arguments = server.value(for: "args"), case let .array(list) = arguments.kind,
              list.count == 1, list.first?.value.text == "--mcp" else { return false }
        if let type = server.value(for: "type") { return type.text == "stdio" }
        return true
    }

    private static func removal(_ member: JSONMember, in group: JSONNode) -> Range<Int> {
        if let previous = group.members.last(where: { $0.range.upperBound <= member.range.lowerBound }) {
            return previous.range.upperBound ..< member.range.upperBound
        }
        if let next = group.members.first(where: { $0.range.lowerBound >= member.range.upperBound }) {
            return member.range.lowerBound ..< next.range.lowerBound
        }
        return member.range
    }
}
