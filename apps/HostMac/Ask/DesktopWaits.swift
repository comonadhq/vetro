struct DesktopWaits: Sendable {
    typealias Wait = @Sendable (Duration) async throws -> Void

    var app: Wait = { try await Task.sleep(for: $0) }
    var watch: Wait = { try await Task.sleep(for: $0) }
}
