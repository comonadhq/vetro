public enum MacPrompt: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case password = 1
    case touchID = 2
    case question = 3
    case permission = 4

    public var isPermissionPrompt: Bool {
        self == .permission
    }

    public var pausesHostClipboardSync: Bool {
        self != .question
    }

    public var supportsBiometricPasswordFill: Bool {
        self == .password || self == .touchID
    }

    public var supportsRemoteDialogAction: Bool {
        self == .permission || self == .question
    }

    public func forPeer(with features: ProtocolFeatureSet) -> Self {
        self == .permission && !features.contains(.permissionPrompts) ? .question : self
    }
}
