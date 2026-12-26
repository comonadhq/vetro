import Darwin
import Foundation

public enum AgentHookPlace {
    public static func app(ofHelper path: String) -> URL {
        URL(fileURLWithPath: path)
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    public static func socket(host: String) -> String {
        folderOfTheUser.appending(path: "\(host)/ask.sock").path(percentEncoded: false)
    }

    private static var folderOfTheUser: URL {
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_DIR, &bytes, bytes.count) > 0,
              let path = String(bytes: bytes.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), encoding: .utf8)
        else {
            return FileManager.default.temporaryDirectory
        }
        return URL(filePath: path)
    }

    public static func settings(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appending(path: ".claude/settings.json")
    }
}
