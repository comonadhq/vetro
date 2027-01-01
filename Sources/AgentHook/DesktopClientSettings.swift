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
        public let check: String
        public let remove: String?
    }

    public func commands(helper: String) -> Commands? {
        let server = "vetro -- \(ShellWord.quoted(helper)) --mcp"
        return switch self {
        case .codex:
            Commands(add: "codex mcp add \(server)", check: "codex mcp list", remove: "codex mcp remove vetro")
        case .openCode:
            Commands(add: "opencode mcp add --global \(server)", check: "opencode mcp list", remove: nil)
        case .claude:
            Commands(
                add: "claude mcp add --scope user \(server)",
                check: "claude mcp list",
                remove: "claude mcp remove --scope user vetro"
            )
        case .cursor, .code: nil
        }
    }

    public var settingsFile: String? {
        switch self {
        case .codex: ".codex/config.toml"
        case .openCode: nil
        case .cursor: ".cursor/mcp.json"
        case .code: "Library/Application Support/Code/User/mcp.json"
        case .claude: ".claude.json"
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
              !helper.contains("$" + "{"), (data?.count ?? 0) <= 4_194_304, settingsFile != nil
        else { throw Problem.unsupported }
        if self == .codex { return try toml(data ?? Data(), helper: helper) }
        return try json(data ?? Data("{}\n".utf8), helper: helper)
    }

    func server(_ helper: String) -> [String: Any] {
        var entry: [String: Any] = ["command": helper, "args": ["--mcp"]]
        if self != .cursor { entry["type"] = "stdio" }
        return entry
    }

    private func json(_ data: Data, helper: String) throws -> Edit {
        let key = self == .code ? "servers" : "mcpServers"
        guard let root = JSONOutline.read(data), case .object = root.kind,
              root.members.filter({ $0.key == key }).count <= 1 else { throw Problem.unsupported }
        let servers = root.value(for: key)
        let container = servers ?? root
        guard case .object = container.kind else { throw Problem.unsupported }
        let value = try JSONSerialization.data(
            withJSONObject: server(helper), options: [.sortedKeys, .withoutEscapingSlashes]
        )
        guard let json = String(data: value, encoding: .utf8) else { throw Problem.unsupported }
        let preview = "\"vetro\": " + json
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

    private func toml(_ data: Data, helper: String) throws -> Edit {
        guard let original = String(data: data, encoding: .utf8), !original.contains("\0"),
              !original.contains("\"\"\""), !original.contains("'''") else { throw Problem.unsupported }
        let path = helper.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let preview = "[mcp_servers.vetro]\ncommand = \"\(path)\"\nargs = [\"--mcp\"]"
        let block = "# Vetro MCP\n" + preview + "\n# End Vetro MCP\n"
        var result = original
        let existing = original.range(of: block, options: .literal)
        if let existing {
            guard existing.lowerBound == original.startIndex || original[..<existing.lowerBound].hasSuffix("\n"),
                  original[existing.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  || original[existing.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[")
            else { throw Problem.conflict }
            result.removeSubrange(existing)
        }
        try Self.checkTables(result)
        if existing == nil {
            if !result.isEmpty, !result.hasSuffix("\n") { result += "\n" }
            result += block
        }
        return Edit(adding: existing == nil, preview: preview, result: Data(result.utf8))
    }

    private static func checkTables(_ document: String) throws {
        var arrays = 0
        for raw in document.split(whereSeparator: \.isNewline) {
            let line = try statement(raw)
            if line.isEmpty { continue }
            if arrays > 0 {
                arrays += try depth(line)
                guard arrays >= 0 else { throw Problem.unsupported }
                continue
            }
            let isTable = line.hasPrefix("[")
            let key: Substring
            if isTable {
                guard line.hasSuffix("]"), try depth(line) == 0 else { throw Problem.unsupported }
                key = line[...]
            } else {
                guard let equal = line.firstIndex(of: "=") else { throw Problem.unsupported }
                key = line[..<equal]
                let value = line[line.index(after: equal)...]
                guard !value.isEmpty else { throw Problem.unsupported }
                arrays = try depth(String(value))
                guard arrays >= 0 else { throw Problem.unsupported }
            }
            try checkKey(key, isTable: isTable)
        }
        guard arrays == 0 else { throw Problem.unsupported }
    }

    private static func checkKey(_ key: Substring, isTable: Bool) throws {
        guard !key.contains("\\u"), !key.contains("\\U") else { throw Problem.unsupported }
        let plain = key.filter { !$0.isWhitespace && !"[]\"'".contains($0) }
        if plain == "mcp_servers.vetro" || plain.hasPrefix("mcp_servers.vetro.") {
            throw Problem.conflict
        }
        guard !plain.isEmpty, plain != "mcp_servers", isTable || !plain.hasPrefix("mcp_servers.")
        else { throw Problem.unsupported }
    }

    private static func statement(_ raw: Substring) throws -> String {
        var text = ""
        var quote: Character?
        var escaped = false
        for character in raw {
            if escaped {
                escaped = false
            } else if let delimiter = quote {
                if character == delimiter { quote = nil }
                if character == "\\", delimiter == "\"" { escaped = true }
            } else if character == "#" {
                break
            } else if character == "\"" || character == "'" {
                quote = character
            }
            if quote != nil, "[]=".contains(character) {
                text.append("_")
            } else {
                text.append(character)
            }
        }
        guard quote == nil else { throw Problem.unsupported }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func depth(_ line: String) throws -> Int {
        var count = 0
        for character in line {
            if character == "[" { count += 1 }
            if character == "]" { count -= 1 }
            guard count <= 64 else { throw Problem.unsupported }
        }
        return count
    }
}
