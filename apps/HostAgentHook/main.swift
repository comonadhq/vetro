import AgentHook
import Foundation

private let hookInput = FileHandle.standardInput.readDataToEndOfFile()

guard let request = AgentHookRequest(hookInput: hookInput),
      let host = Bundle(url: AgentHookPlace.app(ofHelper: CommandLine.arguments[0]))?.bundleIdentifier,
      let output = AgentHookClient.ask(request, at: AgentHookPlace.socket(host: host)).output
else {
    exit(EXIT_SUCCESS)
}

FileHandle.standardOutput.write(Data(output.utf8))
