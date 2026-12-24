import Foundation

public struct AgentCommand: Equatable, Sendable {
    public static let maxFolderBytes = 1024
    public static let maxCommandBytes = 16 * 1024
    public static let maxCommandLines = 400

    public let folder: String
    public let command: String

    public init(folder: String, command: String) throws(ProtocolError) {
        guard folder.hasPrefix("/"), folder.utf8.count <= Self.maxFolderBytes else {
            throw .valueOutOfRange("agent folder out of range")
        }
        guard !command.allSatisfy(\.isWhitespace),
              command.utf8.count <= Self.maxCommandBytes,
              command.utf8.count(where: { $0 == UInt8(ascii: "\n") }) < Self.maxCommandLines
        else {
            throw .valueOutOfRange("agent command out of range")
        }
        self.folder = folder
        self.command = command
    }
}
