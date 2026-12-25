import CoreProtocol
import Darwin
import Foundation
import Testing
@testable import VetroHost

@Suite("Cleanup Programs")
struct CleanupProgramsTests: CleanupScanReading {
    private static let script = Data("#!/bin/sh\nexit 0\n".utf8)
    private static let headers = [
        MH_MAGIC, MH_CIGAM, MH_MAGIC_64, MH_CIGAM_64, FAT_MAGIC, FAT_CIGAM, FAT_MAGIC_64, FAT_CIGAM_64
    ]
    private let cache = "Library/Caches/Coursier"

    @Test(
        "A cache that holds a program stays, with a reason of its own [control:clean-holds-programs]",
        arguments: headers
    )
    func programKeepsTheCache(header: UInt32) throws {
        let fixture = try CleanMacFixture()
        try fixture.write(cache + "/arc/release", bytes: 4096)
        let found = try target(cache, of: .cachesAndLogs, in: fixture)
        try write(Self.program(header), to: cache + "/arc/jdk/bin/java", in: fixture)

        let groups = scan(fixture.scanner())
        #expect(try reasons(of: .cachesAndLogs, in: groups)["~/" + cache] == .holdsPrograms)
        #expect(try !findings(of: .cachesAndLogs, in: groups).items.contains { $0.path == "~/" + cache })
        #expect(CleanupRemover(scanner: fixture.scanner()).remove(found, inStep: Self.runs) == .kept(.holdsPrograms))
        #expect(fixture.exists(cache + "/arc/jdk/bin/java"))
    }

    @Test("A script, or a program file with no run permission, keeps no cache")
    func scriptKeepsNoCache() throws {
        let fixture = try CleanMacFixture()
        try write(Self.script, to: cache + "/bin/run", in: fixture)
        try write(Self.program(MH_MAGIC_64), to: cache + "/bin/part.o", mode: 0o644, in: fixture)
        try write(Data([0xCF]), to: cache + "/bin/short", in: fixture)
        #expect(try target(cache, of: .cachesAndLogs, in: fixture).displayPath == "~/" + cache)
    }

    @Test("A script counts as a program in a program folder", arguments: [
        "Coursier/Tool.app/Contents/MacOS/run", "Coursier/17.jdk/Contents/Home/bin/java",
        "Coursier/Engine.framework/Engine", "Coursier/Plug.BUNDLE/run", "Tool.app/Contents/MacOS/run"
    ])
    func programFolderKeepsTheCache(path: String) throws {
        let fixture = try CleanMacFixture()
        try write(Self.script, to: "Library/Caches/" + path, in: fixture)
        let item = "~/Library/Caches/" + (path.split(separator: "/").first ?? "")
        #expect(try reasons(of: .cachesAndLogs, in: scan(fixture.scanner()))[item] == .holdsPrograms)
    }

    @Test("A file that the Mac can run but not read counts as a program")
    func unreadableProgramKeepsTheCache() throws {
        let fixture = try CleanMacFixture()
        try write(Self.script, to: cache + "/bin/run", mode: 0o111, in: fixture)
        #expect(try reasons(of: .cachesAndLogs, in: scan(fixture.scanner()))["~/" + cache] == .holdsPrograms)
    }

    @Test("Tools make their programs again, so package caches, build data and the rest of a removal can go")
    func programsOfToolsCanGo() throws {
        let fixture = try CleanMacFixture()
        let rest = "Library/Caches/" + CareFiles.stageNamePrefix + UUID().uuidString
        let samples: [(folder: String, kind: CleanupGroupKind)] = [
            (".npm/_cacache", .packageCaches), (CleanMacFixture.project, .buildData), (rest, .cachesAndLogs)
        ]
        for sample in samples {
            try write(Self.program(MH_MAGIC_64), to: sample.folder + "/bin/tool", in: fixture)
        }
        for sample in samples {
            #expect(try target(sample.folder, of: sample.kind, in: fixture).displayPath == "~/" + sample.folder)
        }
    }

    private static func program(_ header: UInt32) -> Data {
        withUnsafeBytes(of: header) { Data($0) } + Data(repeating: 0, count: 4092)
    }

    private func write(_ data: Data, to path: String, mode: mode_t = 0o755, in fixture: CleanMacFixture) throws {
        try fixture.write(path, bytes: 1)
        try data.write(to: fixture.url(path))
        #expect(chmod(fixture.url(path).path, mode) == 0)
    }
}
