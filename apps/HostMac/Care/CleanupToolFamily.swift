import CoreProtocol

enum CleanupToolFamily: CaseIterable, Sendable {
    case swift
    case rust
    case go
    case java
    case javaScript
    case python
    case ruby

    private var programs: Set<String> {
        switch self {
        case .swift:
            [
                "clang", "clang++", "ld", "swift", "swift-build", "swift-driver", "swift-frontend", "swift-package",
                "swift-run", "swift-test", "swiftc", "xcodebuild", "xctest"
            ]
        case .rust: ["cargo", "clippy-driver", "rust-analyzer", "rustc", "rustdoc"]
        case .go: ["go", "gopls"]
        case .java: ["gradle", "java"]
        case .javaScript: ["bun", "node", "npm", "pnpm", "yarn"]
        case .python: ["pip", "python"]
        case .ruby: ["brew", "pod", "ruby"]
        }
    }

    private var toolNames: Set<String> {
        switch self {
        case .swift: ["Swift Package Manager"]
        case .rust: ["Cargo"]
        case .go: ["Go"]
        case .java: ["Gradle"]
        case .javaScript: ["Bun", "npm", "pnpm", "Yarn"]
        case .python: ["pip"]
        case .ruby: ["CocoaPods", "Homebrew"]
        }
    }

    static func running(_ programPaths: [String]) -> [Self] {
        let names = Set(programPaths.map(programName))
        return allCases.filter { !$0.programs.isDisjoint(with: names) }
    }

    func uses(_ relativeParts: [String]) -> Bool {
        switch self {
        case .swift where relativeParts.dropLast() == CleanupPlaces.derivedData[...]: true
        case .java where relativeParts == CleanupPlaces.caches + ["Coursier"]: true
        default:
            (CleanupTool.packageCaches + CleanupTool.buildCaches).contains { tool in
                toolNames.contains(tool.name) && tool.folder == relativeParts
            }
        }
    }

    private static func programName(at path: String) -> String {
        let name = path.split(separator: "/").last?.lowercased() ?? ""
        let version = name.reversed().prefix { $0.isNumber || $0 == "." || $0 == "-" }
        return String(name.dropLast(version.count))
    }
}
