import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

@Suite("Cleanup In Use")
struct CleanupInUseTests: CleanupScanReading {
    @Test(
        "A program that runs from an item keeps it out of the list, in each group [control:clean-running-program]",
        arguments: CleanupGroupKind.allCases
    )
    func runningProgramKeepsItsItem(kind: CleanupGroupKind) throws {
        let fixture = try CleanMacFixture()
        let paths = try #require(CleanMacFixture.offered[kind])
        let programs = paths.map { program(in: $0, of: fixture) }
        fixture.system.change { $0.programs = programs }
        let groups = scan(fixture.scanner())

        #expect(try findings(of: kind, in: groups).items.isEmpty)
        let skipped = try reasons(of: kind, in: groups)
        for path in paths {
            #expect(skipped["~/" + path] == .runningApp, "\(path)")
        }
    }

    @Test(
        "A program that starts after the scan keeps its item, in each group [control:clean-program-after-scan]",
        arguments: CleanupGroupKind.allCases
    )
    func programThatStartsKeepsItsItem(kind: CleanupGroupKind) throws {
        let fixture = try CleanMacFixture()
        let found = targets(of: kind, in: fixture)
        #expect(!found.isEmpty)
        let programs = try #require(CleanMacFixture.offered[kind]).map { program(in: $0, of: fixture) }
        fixture.system.change { $0.programs = programs }

        for target in found {
            let end = CleanupRemover(scanner: fixture.scanner()).remove(target, inStep: Self.runs)
            #expect(end == .kept(.runningApp), "\(target.displayPath)")
            #expect(FileManager.default.fileExists(atPath: target.path))
        }
        #expect(fixture.system.deletedSimulators.isEmpty)
    }

    @Test("Vetro for Mac keeps the build folder that it runs from [control:clean-own-app]")
    func ownAppStays() throws {
        let fixture = try CleanMacFixture()
        let project = CleanMacFixture.project
        let build = try target(project, of: .buildData, in: fixture)
        let ownApp = fixture.url(project + "/Build/Products/Debug/VetroHost.app")
        let scanner = fixture.scanner(hostBundlePath: ownApp.path)
        fixture.system.change { $0.programs = [ownApp.path + "/Contents/MacOS/VetroHost"] }

        #expect(try reasons(of: .buildData, in: scan(scanner)) == ["~/" + project: .vetroHostProtected])
        #expect(CleanupRemover(scanner: scanner).remove(build, inStep: Self.runs) == .kept(.vetroHostProtected))
        #expect(fixture.exists(project + "/deep/item.bin"))
    }

    @Test("An open app keeps a cache that has only the name of the app [control:clean-open-app-name]")
    func nameOfAnOpenAppCounts() throws {
        let fixture = try CleanMacFixture()
        try fixture.write("Library/Caches/Ox/item.bin", bytes: 4096)
        let cache = try target("Library/Caches/Ox", of: .cachesAndLogs, in: fixture)
        fixture.system.change { $0.openApps = [CleanupOpenApp(identifier: "org.maker.main", names: ["Ox"])] }

        #expect(try reasons(of: .cachesAndLogs, in: scan(fixture.scanner()))["~/Library/Caches/Ox"] == .runningApp)
        #expect(CleanupRemover(scanner: fixture.scanner()).remove(cache, inStep: Self.runs) == .kept(.runningApp))
        #expect(fixture.exists("Library/Caches/Ox/item.bin"))
    }

    @Test("Each form of the path of a program counts, and a program beside the item does not")
    func pathFormsAreEqual() throws {
        let fixture = try CleanMacFixture()
        let project = CleanMacFixture.project
        let program = fixture.url(project + "/Build/tool").path
        #expect(program.hasPrefix("/private/"))
        let shortForm = String(program.dropFirst("/private".count))
        for path in [program, "/System/Volumes/Data" + program, shortForm, program.uppercased()] {
            fixture.system.change { $0.programs = [path] }
            let skipped = try reasons(of: .buildData, in: scan(fixture.scanner()))
            #expect(skipped == ["~/" + project: .runningApp], "\(path)")
        }
        fixture.system.change { $0.programs = [fixture.url(project + "-2/tool").path, "/usr/bin/tool"] }
        #expect(try reasons(of: .buildData, in: scan(fixture.scanner())).isEmpty)
    }

    @Test("An open simulator says that it is in use, and an unknown one stays out, also with programs in them")
    func openSimulatorIsInUse() throws {
        let fixture = try CleanMacFixture()
        let folders = [CleanMacFixture.openSimulator, CleanMacFixture.unknownSimulator].map {
            CleanMacFixture.devices + $0.uuidString
        }
        let programs = folders.map { fixture.url($0 + "/data/Tool.app/Tool").path }
        fixture.system.change { $0.programs = programs }
        #expect(try reasons(of: .simulators, in: scan(fixture.scanner())) == ["~/" + folders[0]: .inUse])
    }

    @Test("When the Mac cannot list its programs, each item stays")
    func unknownProgramsKeepAll() throws {
        let fixture = try CleanMacFixture()
        let build = try target(CleanMacFixture.project, of: .buildData, in: fixture)
        fixture.system.change { $0.programs = nil }
        for scanned in scan(fixture.scanner()) {
            #expect(scanned.targets.isEmpty, "\(scanned.group.kind)")
        }
        #expect(CleanupRemover(scanner: fixture.scanner()).remove(build, inStep: Self.runs) == .kept(.inUse))
    }

    @Test("The Mac lists its own running program")
    func systemListsPrograms() throws {
        let own = try CareFiles.canonicalRealPath(#require(Bundle.main.executablePath))
        let programs = try #require(SystemCleanupPort().programPaths())
        #expect(programs.contains { CarePathNormalizer.withoutSystemLinks($0) == own })
    }

    private func program(in path: String, of fixture: CleanMacFixture) -> String {
        let isFile = [".dmg", ".mov", ".plist"].contains(where: path.hasSuffix)
        return fixture.url(isFile ? path : path + "/deep/item.bin").path
    }
}
