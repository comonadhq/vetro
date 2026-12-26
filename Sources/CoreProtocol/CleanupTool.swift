public struct CleanupTool: Equatable, Sendable {
    public static let packageCaches = [
        Self("Swift Package Manager", "Library", "Caches", "org.swift.swiftpm"),
        Self("Homebrew", "Library", "Caches", "Homebrew"),
        Self("Yarn", "Library", "Caches", "Yarn"),
        Self("pnpm", "Library", "Caches", "pnpm"),
        Self("pip", "Library", "Caches", "pip"),
        Self("CocoaPods", "Library", "Caches", "CocoaPods"),
        Self("npm", ".npm", "_cacache"),
        Self("Bun", ".bun", "install", "cache"),
        Self("Gradle", ".gradle", "caches"),
        Self("Gradle", ".gradle", "wrapper", "dists"),
        Self("Cargo", ".cargo", "registry", "cache"),
        Self("Cargo", ".cargo", "registry", "src"),
        Self("Cargo", ".cargo", "registry", "index"),
        Self("Cargo", ".cargo", "git", "db"),
        Self("Cargo", ".cargo", "git", "checkouts"),
        Self("Go", "go", "pkg", "mod")
    ]
    public static let buildCaches = [Self("Go", "Library", "Caches", "go-build")]

    public let name: String
    public let folder: [String]

    private init(_ name: String, _ folder: String...) {
        self.name = name
        self.folder = folder
    }

    public init?(displayPath: String) {
        let tools = Self.packageCaches + Self.buildCaches
        guard let tool = tools.first(where: { "~/" + $0.folder.joined(separator: "/") == displayPath }) else {
            return nil
        }
        self = tool
    }
}
