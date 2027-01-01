import Foundation
import Security

enum HostAppCopy {
    @concurrent
    static func make(of bundle: URL, at target: URL) async -> Bool {
        guard let requirement = ownRequirement() else {
            return false
        }
        return make(of: bundle, at: target) { isSigned($0, as: requirement) }
    }

    @concurrent
    static func isOwn(_ bundle: URL) async -> Bool {
        ownRequirement().map { isSigned(bundle, as: $0) } ?? false
    }

    static func hasOwnSigner(_ bundle: URL) -> Bool {
        ownRequirement().map { isSigned(bundle, as: $0, checking: kSecCSBasicValidateOnly) } ?? false
    }

    static func make(of bundle: URL, at target: URL, isTrusted: (URL) -> Bool) -> Bool {
        let files = FileManager.default
        let folder = target.deletingLastPathComponent()
        let draft = folder.appending(
            path: ".\(UUID().uuidString)-\(target.lastPathComponent)",
            directoryHint: .isDirectory
        )
        guard isTrusted(bundle), !files.fileExists(atPath: target.path(percentEncoded: false)) else {
            return false
        }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.copyItem(at: bundle, to: draft)
            guard isTrusted(draft), removeQuarantine(from: draft) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try files.moveItem(at: draft, to: target)
            return true
        } catch {
            try? files.removeItem(at: draft)
            return false
        }
    }

    static func removeQuarantine(from bundle: URL) -> Bool {
        let name = "com.apple.quarantine"
        let inside = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []
        return ([bundle] + inside).allSatisfy { file in
            let path = file.path(percentEncoded: false)
            return removexattr(path, name, XATTR_NOFOLLOW) == 0 || errno == ENOATTR
        }
    }

    private static func ownRequirement() -> SecRequirement? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess
        else {
            return nil
        }
        var file: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file else {
            return nil
        }
        var requirement: SecRequirement?
        return SecCodeCopyDesignatedRequirement(file, [], &requirement) == errSecSuccess ? requirement : nil
    }

    private static func isSigned(
        _ bundle: URL,
        as requirement: SecRequirement,
        checking parts: UInt32 = kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate
    ) -> Bool {
        var file: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &file) == errSecSuccess, let file else {
            return false
        }
        return SecStaticCodeCheckValidity(file, SecCSFlags(rawValue: parts), requirement) == errSecSuccess
    }
}
