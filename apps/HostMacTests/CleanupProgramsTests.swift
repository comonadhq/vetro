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

    @Test("A cache that holds a program stays, with a reason of its own [control:clean-holds-programs]")
    func programKeepsTheCache() throws {
        let fixture = try CleanMacFixture()
        let caches = Self.headers.indices.map { "Library/Caches/Store \($0)" }
        for cache in caches {
            try fixture.write(cache + "/arc/release", bytes: 4096)
        }
        let found = targets(of: .otherCaches, in: fixture)
        for (cache, header) in zip(caches, Self.headers) {
            try write(Self.program(header), to: cache + "/arc/jdk/bin/java", in: fixture)
        }

        let groups = scan(fixture.scanner())
        let skipped = try reasons(of: .otherCaches, in: groups)
        let offered = try findings(of: .otherCaches, in: groups).items.map(\.path)
        for (cache, header) in zip(caches, Self.headers) {
            #expect(skipped["~/" + cache] == .holdsPrograms, "\(header)")
            #expect(!offered.contains("~/" + cache), "\(header)")
            let target = try #require(found.first { $0.displayPath == "~/" + cache })
            let end = CleanupRemover(scanner: fixture.scanner()).remove(target, inStep: Self.runs)
            #expect(end == .kept(.holdsPrograms), "\(header)")
            #expect(fixture.exists(cache + "/arc/jdk/bin/java"))
        }
    }

    @Test("A script, or a program file with no run permission, keeps no cache")
    func scriptKeepsNoCache() throws {
        let fixture = try CleanMacFixture()
        try write(Self.script, to: cache + "/bin/run", in: fixture)
        try write(Self.program(MH_MAGIC_64), to: cache + "/bin/part.o", mode: 0o644, in: fixture)
        try write(Data([0xCF]), to: cache + "/bin/short", in: fixture)
        #expect(try target(cache, of: .otherCaches, in: fixture).displayPath == "~/" + cache)
    }

    @Test("A script counts as a program in a program folder")
    func programFolderKeepsTheCache() throws {
        let fixture = try CleanMacFixture()
        let caches = ["Store 1", "Store 2", "Store 3", "Store 4", "Tool.app"]
        let scripts = [
            "Tool.app/Contents/MacOS/run", "17.jdk/Contents/Home/bin/java", "Engine.framework/Engine",
            "Plug.BUNDLE/run", "Contents/MacOS/run"
        ]
        for (cache, path) in zip(caches, scripts) {
            try write(Self.script, to: "Library/Caches/\(cache)/\(path)", in: fixture)
        }
        let skipped = try reasons(of: .otherCaches, in: scan(fixture.scanner()))
        for cache in caches {
            #expect(skipped["~/Library/Caches/" + cache] == .holdsPrograms, "\(cache)")
        }
    }

    @Test("A file that the Mac can run but not read counts as a program")
    func unreadableProgramKeepsTheCache() throws {
        let fixture = try CleanMacFixture()
        try write(Self.script, to: cache + "/bin/run", mode: 0o111, in: fixture)
        #expect(try reasons(of: .otherCaches, in: scan(fixture.scanner()))["~/" + cache] == .holdsPrograms)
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
