import AgentHook
import Foundation

if CommandLine.arguments.dropFirst().first == "--mcp" {
    guard let host = Bundle(url: AgentHookPlace.app(ofHelper: CommandLine.arguments[0]))?.bundleIdentifier
    else { exit(EXIT_FAILURE) }
    var session = DesktopToolStream(path: DesktopTool.socket(host: host)) { result in
        FileHandle.standardOutput.write(result + Data([10]))
    }
    var packet = Data()
    while true {
        let chunk = FileHandle.standardInput.availableData
        if chunk.isEmpty { break }
        for byte in chunk {
            if byte == 10 {
                session.receive(packet)
                packet.removeAll(keepingCapacity: true)
            } else {
                guard packet.count < AgentHookFrame.maxBytes else { exit(EXIT_FAILURE) }
                packet.append(byte)
            }
        }
    }
    session.close()
    exit(EXIT_SUCCESS)
}

private let hookInput = FileHandle.standardInput.readDataToEndOfFile()

guard let request = AgentHookRequest(hookInput: hookInput),
      let host = Bundle(url: AgentHookPlace.app(ofHelper: CommandLine.arguments[0]))?.bundleIdentifier,
      let output = AgentHookClient.ask(request, at: AgentHookPlace.socket(host: host)).output
else {
    exit(EXIT_SUCCESS)
}

FileHandle.standardOutput.write(Data(output.utf8))
