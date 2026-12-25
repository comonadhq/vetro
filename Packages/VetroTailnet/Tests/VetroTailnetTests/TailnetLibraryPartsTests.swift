import Foundation
import Testing

@Suite("The parts of the Go library", .timeLimit(.minutes(1)))
struct TailnetLibraryPartsTests {
    @Test("Each platform of the apps has one part, for Apple silicon and version 27 [control:ci-library-parts]")
    func eachPlatformHasOnePart() async throws {
        let library = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "build/VetroTailnetGo.xcframework")
        let info = try PropertyListDecoder().decode(
            LibraryInfo.self,
            from: Data(contentsOf: library.appending(path: "Info.plist"))
        )

        #expect(info.parts.map(\.name).sorted() == ["ios-arm64", "ios-arm64-simulator", "macos-arm64"])
        for part in info.parts {
            let file = library.appending(path: part.name).appending(path: part.file)
            #expect(try await minimumVersions(in: file) == ["27.0"], "\(part.name)")
        }
    }

    private func minimumVersions(in file: URL) async throws -> Set<String> {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/xcrun")
        process.arguments = ["otool", "-l", file.path(percentEncoded: false)]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        var versions: Set<String> = []
        for try await line in output.fileHandleForReading.bytes.lines {
            let words = line.split(separator: " ")
            if words.first == "minos", let version = words.last {
                versions.insert(String(version))
            }
        }
        return versions
    }
}

private struct LibraryInfo: Decodable {
    struct Part: Decodable {
        let name: String
        let file: String

        enum CodingKeys: String, CodingKey {
            case name = "LibraryIdentifier"
            case file = "LibraryPath"
        }
    }

    let parts: [Part]

    enum CodingKeys: String, CodingKey {
        case parts = "AvailableLibraries"
    }
}
