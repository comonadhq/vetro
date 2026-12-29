import Foundation

public struct AgentHookRequest: Codable, Equatable, Sendable {
    public let folder: String
    public let command: String
    public let reportedClient: DesktopClient?

    public init(folder: String, command: String, reportedClient: DesktopClient? = nil) {
        self.folder = folder
        self.command = command
        self.reportedClient = reportedClient
    }

    public init?(hookInput: Data) {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let input = try? decoder.decode(HookInput.self, from: hookInput),
              input.hookEventName == "PermissionRequest",
              input.toolName == "Bash",
              !input.toolInput.canWidenItsRights
        else {
            return nil
        }
        self.init(folder: input.cwd, command: input.toolInput.command)
    }
}

private struct HookInput: Decodable {
    let hookEventName: String
    let toolName: String
    let cwd: String
    let toolInput: ShellInput
}

private struct ShellInput: Decodable {
    private struct Key: CodingKey {
        static let command = Self(stringValue: "command")
        static let leavesSandbox = Self(stringValue: "dangerouslyDisableSandbox")
        static let harmless: Set = ["command", "description", "timeout", "runInBackground"]

        let stringValue: String
        let intValue: Int? = nil

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue _: Int) {
            nil
        }
    }

    let command: String
    let canWidenItsRights: Bool

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        command = try values.decode(String.self, forKey: .command)
        let staysInSandbox = try values.decodeIfPresent(Bool.self, forKey: .leavesSandbox) != true
        canWidenItsRights = !staysInSandbox || values.allKeys.contains {
            !Key.harmless.contains($0.stringValue) && $0.stringValue != Key.leavesSandbox.stringValue
        }
    }
}

public enum AgentHookAnswer: UInt8, CaseIterable, Sendable {
    case allow = 1
    case denied = 2
    case notApproved = 3
    case noDecision = 4

    public var output: String? {
        switch self {
        case .allow:
            #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
        case .denied:
            Self.refusal("The person denied this request on the phone.")
        case .notApproved:
            Self.refusal("This request got no approval on the phone.")
        case .noDecision:
            nil
        }
    }

    private static func refusal(_ message: String) -> String {
        #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","#
            + #""decision":{"behavior":"deny","message":""# + message + #""}}}"#
    }
}

public enum AgentHookFrame {
    public static let maxBytes = 64 * 1024
    private static let version: UInt8 = 1

    public static func encode(_ request: AgentHookRequest) -> Data? {
        guard let body = try? JSONEncoder().encode(request), body.count <= maxBytes else {
            return nil
        }
        let count = UInt32(body.count)
        return Data([version] + [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: count >> $0) }) + body
    }

    public static func bodyLength(header: Data) -> Int? {
        let bytes = Array(header)
        guard bytes.count == 5, bytes[0] == version else {
            return nil
        }
        let count = bytes.dropFirst().reduce(0) { $0 << 8 | Int($1) }
        return (1 ... maxBytes).contains(count) ? count : nil
    }

    public static func decode(body: Data) -> AgentHookRequest? {
        try? JSONDecoder().decode(AgentHookRequest.self, from: body)
    }
}
