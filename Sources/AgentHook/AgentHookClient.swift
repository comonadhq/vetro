import Foundation

public enum AgentHookClient {
    private static let answerTime = Duration.seconds(148)

    public static func ask(_ request: AgentHookRequest, at path: String) -> AgentHookAnswer {
        guard let frame = AgentHookFrame.encode(request), let connection = UnixSocket.make() else {
            return .noDecision
        }
        defer { connection.close() }
        guard connection.connect(to: path),
              connection.isFromSameUser,
              connection.write(frame),
              let byte = connection.read(1, within: answerTime)?.first
        else {
            return .noDecision
        }
        return AgentHookAnswer(rawValue: byte) ?? .noDecision
    }
}
