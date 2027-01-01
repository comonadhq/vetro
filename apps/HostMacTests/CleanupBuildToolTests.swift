import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

struct BuildToolSample: Sendable {
    let program: String
    let kind: CleanupGroupKind
    let folder: String
}

@Suite("Cleanup Build Tools")
struct CleanupBuildToolTests: CleanupScanReading {
    private static let samples = [
        BuildToolSample(program: "/opt/rust/bin/cargo", kind: .packageCaches, folder: ".cargo/registry/src"),
        BuildToolSample(program: "/opt/rust/bin/rustc", kind: .packageCaches, folder: ".cargo/git/checkouts"),
        BuildToolSample(program: "/usr/local/go/bin/go", kind: .packageCaches, folder: "go/pkg/mod"),
        BuildToolSample(program: "/usr/local/go/bin/go", kind: .buildData, folder: "Library/Caches/go-build"),
        BuildToolSample(program: "/Library/Java/jdk/bin/java", kind: .packageCaches, folder: ".gradle/caches"),
        BuildToolSample(program: "/Library/Java/jdk/bin/java", kind: .otherCaches, folder: "Library/Caches/Coursier"),
        BuildToolSample(program: "/opt/homebrew/bin/node", kind: .packageCaches, folder: ".npm/_cacache"),
        BuildToolSample(program: "/opt/homebrew/bin/python3.14", kind: .packageCaches, folder: "Library/Caches/pip"),
        BuildToolSample(program: "/opt/homebrew/bin/ruby", kind: .packageCaches, folder: "Library/Caches/Homebrew"),
        BuildToolSample(program: "/usr/bin/swift-frontend", kind: .buildData, folder: CleanMacFixture.project),
        BuildToolSample(
            program: "/usr/bin/xcodebuild",
            kind: .packageCaches,
            folder: "Library/Caches/org.swift.swiftpm"
        )
    ]

    @Test("While a build tool runs, its caches stay, at the scan and at the removal [control:clean-build-tool]")
    func toolKeepsItsCaches() throws {
        let fixture = try CleanMacFixture()
        for sample in Self.samples {
            try fixture.write(sample.folder + "/part/item.bin", bytes: 4096)
        }
        let found = scan(fixture.scanner()).flatMap(\.targets)
        fixture.system.change { $0.programs = Self.samples.map(\.program) }
        let groups = scan(fixture.scanner())

        for sample in Self.samples {
            let path = "~/" + sample.folder
            #expect(try reasons(of: sample.kind, in: groups)[path] == .inUse, "\(path)")
            let cache = try #require(found.first { $0.kind == sample.kind && $0.displayPath == path })
            fixture.system.change { $0.programs = [sample.program] }
            let end = CleanupRemover(scanner: fixture.scanner()).remove(cache, inStep: Self.runs)
            #expect(end == .kept(.inUse), "\(sample.program) \(path)")
            #expect(fixture.exists(sample.folder + "/part/item.bin"))
        }
    }

    @Test("A server that runs for days keeps only the caches of its own family")
    func otherFamiliesStayUseful() throws {
        let fixture = try CleanMacFixture()
        fixture.system.change { $0.programs = ["/opt/homebrew/bin/node", "/Library/Java/jdk/bin/java"] }
        let groups = scan(fixture.scanner())

        #expect(try findings(of: .packageCaches, in: groups).items.map(\.path) == ["~/Library/Caches/Homebrew"])
        #expect(try findings(of: .buildData, in: groups).items.count == 2)
        #expect(try findings(of: .cachesAndLogs, in: groups).items.count == 2)
    }

    @Test("Each package cache and each build folder has a family of tools")
    func eachCacheHasAFamily() {
        for kind in [CleanupGroupKind.packageCaches, .buildData] {
            for place in CleanupPlaces.places(for: kind) where place.reach != .restOfARemoval {
                let parts = place.reach == .folderItself ? place.folder : place.folder + ["Project-x"]
                #expect(CleanupToolFamily.allCases.contains { $0.uses(parts) }, "\(parts)")
            }
        }
    }
}
