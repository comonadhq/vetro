import VetroTailnetGo

/// The tailscale.com module that the linked Go library holds, as `tailscale.com@<version>`.
public func linkedTailnetVersion() -> String {
    let version = VetroTailnetVersion()
    defer { VetroTailnetFreeString(version) }
    return String(cString: version)
}
