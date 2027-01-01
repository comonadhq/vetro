import Foundation
import Testing
@testable import VetroClient

func repositoryFile(_ path: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../\(path)").standardized
}

@Suite("The parts that are not ready for the store")
struct BuildPartTests {
    @Test("A Debug build has both parts, so their tests run [control:parts-in-debug]")
    func debugBuildHasBothParts() {
        #if VETRO_WORD_LINE && VETRO_CALL_MICROPHONE
            #expect(VetroFunction.microphoneOfMac == [.useAsMicrophone])
        #else
            Issue.record("A Debug build misses a part, so its tests do not run")
        #endif
    }

    @Test("Each file of a part is on the list of the files that a release leaves out [control:parts-left-out]")
    func eachFileOfAPartIsOnItsList() throws {
        let settings = try String(contentsOf: repositoryFile("Config/Base.xcconfig"), encoding: .utf8)
        func files(_ name: String) throws -> Set<String> {
            let line = settings.split(separator: "\n").first { $0.hasPrefix("\(name) =") }
            return try Set(#require(line).split(separator: "=")[1].split(separator: " ").map(String.init))
        }
        let folder = repositoryFile("apps/ClientApple/Microphone")
        let inFolder = try Set(FileManager.default.contentsOfDirectory(atPath: folder.path))
        #expect(try inFolder.isSubset(of: files("VETRO_WORD_LINE_FILES")))
        #expect(try files("VETRO_CALL_MICROPHONE_FILES").isDisjoint(with: files("VETRO_WORD_LINE_FILES")))
        for name in ["VETRO_LEFT_OUT_", "VETRO_LEFT_OUT_VETRO_CALL_MICROPHONE"] {
            #expect(try files(name).contains("$(VETRO_WORD_LINE_FILES)"))
        }
        for name in ["VETRO_LEFT_OUT_", "VETRO_LEFT_OUT_VETRO_WORD_LINE"] {
            #expect(try files(name).contains("$(VETRO_CALL_MICROPHONE_FILES)"))
        }
    }

    @Test("The texts of the lent microphone are in nine languages [control:lend-languages]")
    func textsHaveNineLanguages() throws {
        let url = repositoryFile("apps/ClientApple/Microphone/WordLine.xcstrings")
        let catalog = try StringCatalogFile.load(from: url)
        let violations = StringCatalogAudit.audit(
            catalog: catalog,
            requiredLanguages: StringCatalogTests.expectedLanguages,
            expectedSourceLanguage: "en-GB"
        )
        #expect(violations.isEmpty, "\(violations)")
        let function = VetroFunction.useAsMicrophone
        for text in [function.title, function.sentence] + function.words {
            #expect(text.table == "WordLine" && catalog.strings[text.key] != nil)
        }
        let german = try #require(Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
        let title = german.localizedString(forKey: "Use as Microphone", value: nil, table: "WordLine")
        #expect(title == "Als Mikrofon verwenden")
    }
}
