import CryptoKit
import Foundation

enum CleanupFingerprint {
    static func make(of identity: CareFileIdentity, sizeBytes: UInt64, changedAt: Date) -> UInt64 {
        var hash = SHA256()
        let seconds = UInt64(max(0, changedAt.timeIntervalSince1970))
        for part in [identity.device, identity.inode, sizeBytes, seconds] {
            withUnsafeBytes(of: part.littleEndian) { hash.update(bufferPointer: $0) }
        }
        return hash.finalize().prefix(8).reduce(0) { $0 << 8 | UInt64($1) }
    }

    static func make(of attributes: CareFileAttributes) -> UInt64 {
        make(of: attributes.identity, sizeBytes: attributes.sizeBytes, changedAt: attributes.changedAt)
    }

    static func make(of attributes: CareFileAttributes, contents size: CareDirectorySizeResult) -> UInt64 {
        make(
            of: attributes.identity,
            sizeBytes: size.bytes,
            changedAt: max(size.newestChange, attributes.changedAt)
        )
    }
}
