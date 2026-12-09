import Foundation
import SwiftUI
import Testing
@testable import VetroHost

@Suite("App display naming")
struct AppDisplayNamingTests {
    @Test(
        "User-visible repo files contain zero Vetro Client or Vetro Host strings [control:app-display-names-clean]"
    )
    func userVisibleRepositoryFilesContainZeroOldAppNames() throws {
        let positiveControl = Self.oldAppNameMatches(in: "Open Vetro Host or Vetro Client on your Mac.")
        #expect(positiveControl == ["Vetro Host", "Vetro Client"])

        let repoRoot = Self.repositoryRoot()
        let scannedFiles = try Self.userVisibleFiles(under: repoRoot)
        #expect(scannedFiles.count >= 100)

        var violations: [String] = []
        for fileURL in scannedFiles {
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            let relativePath = fileURL.path.replacingOccurrences(of: repoRoot.path + "/", with: "")
            for (index, line) in content.components(separatedBy: .newlines).enumerated() {
                let hits = Self.oldAppNameMatches(in: line)
                if !hits.isEmpty {
                    violations.append("\(relativePath):\(index + 1): \(hits.joined(separator: ", "))")
                }
            }
        }

        #expect(violations.isEmpty, "Old app names remain:\n\(violations.joined(separator: "\n"))")
    }

    @Test("Host bundle metadata and rendered views name Vetro for Mac while technical identifiers stay fixed")
    @MainActor
    func hostBundleDisplayNameAndRenderedViewsUseVetroForMac() throws {
        let infoURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        let plist = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: infoURL), format: nil) as? [String: Any]
        )

        #expect(plist["CFBundleDisplayName"] as? String == "Vetro for Mac")
        let localNetworkDesc = try #require(plist["NSLocalNetworkUsageDescription"] as? String)
        #expect(localNetworkDesc.contains("Vetro for Mac"))
        #expect(Self.oldAppNameMatches(in: localNetworkDesc).isEmpty)
        #expect(plist["CFBundleIdentifier"] as? String == "uk.co.comonad.vetro.host")
        #expect(plist["CFBundleExecutable"] as? String == "VetroHost")
        #expect(plist["NSBonjourServices"] as? [String] == ["_vetro._udp"])

        let menuBarText = try visibleText(of: MenuBarFixture.idle)
        #expect(menuBarText.contains("Vetro for Mac"))
        #expect(Self.oldAppNameMatches(in: menuBarText).isEmpty)

        let generalText = try visibleText(of: PaneFixture.general, size: CGSize(width: 880, height: 560))
        #expect(generalText.contains("Vetro for Mac"))
        #expect(Self.oldAppNameMatches(in: generalText).isEmpty)

        let approvalText = try visibleText(of: PairDeviceFixture.signInApproval)
        #expect(approvalText.contains("Vetro for Mac"))
        #expect(Self.oldAppNameMatches(in: approvalText).isEmpty)
    }

    @Test("CONTEXT.md keeps Host and Client as internal domain terms")
    func glossaryKeepsInternalHostAndClientTerms() throws {
        let contextURL = Self.repositoryRoot().appendingPathComponent("CONTEXT.md")
        let glossary = try String(contentsOf: contextURL, encoding: .utf8)
        #expect(glossary.contains("**Host**:"))
        #expect(glossary.contains("**Client**:"))
    }
}

private extension AppDisplayNamingTests {
    static func repositoryRoot(filePath: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(filePath)")
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    static func userVisibleFiles(under repoRoot: URL) throws -> [URL] {
        let directories: [(String, Set<String>)] = [
            ("apps/HostMac", ["swift", "plist"]),
            ("apps/ClientApple", ["swift", "plist"]),
            ("Sources/NetworkAdapters", ["swift"]),
            ("apps/website/src", ["ts", "tsx"]),
            ("docs/reference", ["md"]),
            ("docs/plans/vetro-v1", ["md"])
        ]
        var files: [URL] = []
        let fm = FileManager.default
        for (relativeDir, extensions) in directories {
            let dirURL = repoRoot.appendingPathComponent(relativeDir, isDirectory: true)
            guard let enumerator = fm.enumerator(
                at: dirURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for case let url as URL in enumerator {
                let ext = url.pathExtension.lowercased()
                guard extensions.contains(ext) else {
                    continue
                }
                if url.lastPathComponent.hasSuffix(".test.ts")
                    || url.lastPathComponent.hasSuffix(".test.tsx")
                    || url.lastPathComponent == "B19.md"
                    || url.lastPathComponent == "b19-s1-app-rename-contract.md" {
                    continue
                }
                files.append(url)
            }
        }
        let explicitPaths = [
            "project.yml",
            "README.md",
            "SECURITY.md",
            "docs/self-building.md",
            "docs/architecture.md",
            "docs/brand.md",
            "scripts/package-host-dmg.sh",
            "scripts/generate-host-appcast.sh",
            "scripts/generate-homebrew-cask.sh",
            ".github/workflows/release-host-dmg.yml"
        ]
        for path in explicitPaths {
            let url = repoRoot.appendingPathComponent(path)
            if fm.fileExists(atPath: url.path) {
                files.append(url)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    static func oldAppNameMatches(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"\bVetro\s+(?:Client|Host)\b"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }
}
