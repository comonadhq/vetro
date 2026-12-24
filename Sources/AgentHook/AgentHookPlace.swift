import Foundation

public enum AgentHookPlace {
    public static func app(ofHelper path: String) -> URL {
        URL(fileURLWithPath: path)
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    public static func socket(
        host: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        home.appending(path: "Library/Application Support/\(host)/agent/ask.sock").path(percentEncoded: false)
    }

    public static func settings(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appending(path: ".claude/settings.json")
    }
}
