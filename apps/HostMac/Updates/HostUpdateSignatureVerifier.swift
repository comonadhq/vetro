import CoreProtocol
import CryptoKit
import Foundation
import Security

struct HostUpdateStagedVerificationInput: Equatable, Sendable {
    let expectedVersion: HostUpdateVersionInfo
    let expectedEdPublicKeyBase64: String
    let expectedEdSignatureBase64: String
    let expectedArchiveSHA256: Data?
    let hostBundleURL: URL
    let hostBundleIdentifier: String
    let minimumModifiedAt: Date

    init(
        expectedVersion: HostUpdateVersionInfo,
        expectedEdPublicKeyBase64: String,
        expectedEdSignatureBase64: String,
        expectedArchiveSHA256: Data? = nil,
        hostBundleURL: URL,
        hostBundleIdentifier: String,
        minimumModifiedAt: Date
    ) {
        self.expectedVersion = expectedVersion
        self.expectedEdPublicKeyBase64 = expectedEdPublicKeyBase64
        self.expectedEdSignatureBase64 = expectedEdSignatureBase64
        self.expectedArchiveSHA256 = expectedArchiveSHA256
        self.hostBundleURL = hostBundleURL
        self.hostBundleIdentifier = hostBundleIdentifier
        self.minimumModifiedAt = minimumModifiedAt
    }
}

struct HostUpdateDownloadedArchiveCheckInput: Equatable, Sendable {
    let bundleIdentifier: String
    let expectedArchiveSHA256: Data
    let expectedEdPublicKeyBase64: String
    let expectedEdSignatureBase64: String
    let minimumModifiedAt: Date
    let preDownloadTokenNames: Set<String>?
    let forcePurge: Bool

    init(
        bundleIdentifier: String,
        expectedArchiveSHA256: Data,
        expectedEdPublicKeyBase64: String,
        expectedEdSignatureBase64: String,
        minimumModifiedAt: Date,
        preDownloadTokenNames: Set<String>? = nil,
        forcePurge: Bool = false
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.expectedArchiveSHA256 = expectedArchiveSHA256
        self.expectedEdPublicKeyBase64 = expectedEdPublicKeyBase64
        self.expectedEdSignatureBase64 = expectedEdSignatureBase64
        self.minimumModifiedAt = minimumModifiedAt
        self.preDownloadTokenNames = preDownloadTokenNames
        self.forcePurge = forcePurge
    }
}

enum HostUpdateSignatureVerificationResult: Equatable, Sendable {
    case verified
    case rejectedEd25519
    case rejectedDeveloperID
    case missingStagedArtifact
}

protocol HostUpdateSignatureVerifying: Sendable {
    func verifyStagedUpdate(_ input: HostUpdateStagedVerificationInput) -> HostUpdateSignatureVerificationResult
    func existingPersistentDownloadTokenNames(bundleIdentifier: String) -> Set<String>
    func verifyAndPurgeUnverifiedPersistentDownloads(_ input: HostUpdateDownloadedArchiveCheckInput) -> Bool
}

extension HostUpdateSignatureVerifying {
    func existingPersistentDownloadTokenNames(bundleIdentifier _: String) -> Set<String> {
        []
    }

    func verifyAndPurgeUnverifiedPersistentDownloads(_: HostUpdateDownloadedArchiveCheckInput) -> Bool {
        true
    }
}

struct SystemHostUpdateSignatureVerifier: HostUpdateSignatureVerifying {
    typealias CodeSignatureChecker = @Sendable (_ stagedBundleURL: URL, _ hostBundleURL: URL, _ bundleID: String)
        -> Bool

    private static let sparkleBundleIdentifier = "org.sparkle-project.Sparkle"
    private static let problematicBundleExtensions = [
        ".app", ".service", ".xpc", ".appex", ".bundle", ".plugin", ".saver", ".kext"
    ]

    private let installationRootOverride: URL?
    let persistentDownloadsRootOverride: URL?
    private let codeSignatureChecker: CodeSignatureChecker

    init(
        installationRootOverride: URL? = nil,
        persistentDownloadsRootOverride: URL? = nil,
        codeSignatureChecker: @escaping CodeSignatureChecker =
            SystemHostUpdateSignatureVerifier.defaultVerifyDeveloperIDCodeSignature
    ) {
        self.installationRootOverride = installationRootOverride
        self.persistentDownloadsRootOverride = persistentDownloadsRootOverride
        self.codeSignatureChecker = codeSignatureChecker
    }

    static func isValidBase64Ed25519Signature(_ raw: String?) -> Bool {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              let data = Data(base64Encoded: trimmed),
              data.count == 64
        else {
            return false
        }
        return true
    }

    func verifyStagedUpdate(_ input: HostUpdateStagedVerificationInput) -> HostUpdateSignatureVerificationResult {
        guard let root = installationRootOverride ?? Self.sparkleInstallationRootURL(
            bundleIdentifier: input.hostBundleIdentifier
        ), let staged = Self.findStagedArtifacts(
            in: root,
            hostBundleURL: input.hostBundleURL,
            bundleIdentifier: input.hostBundleIdentifier,
            expectedVersion: input.expectedVersion,
            minimumModifiedAt: input.minimumModifiedAt
        ) else {
            return .missingStagedArtifact
        }
        guard Self.verifyEd25519Archive(
            archiveURL: staged.archiveURL,
            publicKeyBase64: input.expectedEdPublicKeyBase64,
            signatureBase64: input.expectedEdSignatureBase64
        ) else {
            return .rejectedEd25519
        }
        if let expectedSHA256 = input.expectedArchiveSHA256 {
            guard let archiveData = try? Data(contentsOf: staged.archiveURL, options: .mappedIfSafe),
                  Data(SHA256.hash(data: archiveData)) == expectedSHA256
            else {
                return .rejectedEd25519
            }
        }
        guard codeSignatureChecker(staged.appBundleURL, input.hostBundleURL, input.hostBundleIdentifier) else {
            return .rejectedDeveloperID
        }
        return .verified
    }
}

extension SystemHostUpdateSignatureVerifier {
    static func verifyEd25519Archive(
        archiveURL: URL,
        publicKeyBase64: String,
        signatureBase64: String
    ) -> Bool {
        let trimmedKey = publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSig = signatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let keyData = Data(base64Encoded: trimmedKey),
              keyData.count == 32,
              let sigData = Data(base64Encoded: trimmedSig),
              sigData.count == 64,
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let archiveData = try? Data(contentsOf: archiveURL, options: .mappedIfSafe),
              !archiveData.isEmpty
        else {
            return false
        }
        return publicKey.isValidSignature(sigData, for: archiveData)
    }

    static func defaultVerifyDeveloperIDCodeSignature(
        stagedBundleURL: URL,
        hostBundleURL: URL,
        bundleIdentifier: String
    ) -> Bool {
        var hostCodeRef: SecStaticCode?
        guard SecStaticCodeCreateWithPath(hostBundleURL as CFURL, [], &hostCodeRef) == errSecSuccess,
              let hostCode = hostCodeRef
        else {
            return false
        }
        var hostRequirementRef: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(hostCode, [], &hostRequirementRef) == errSecSuccess,
              let hostRequirement = hostRequirementRef,
              let hostTeamID = teamIdentifier(for: hostCode),
              !hostTeamID.isEmpty,
              isSafeRequirementLiteral(hostTeamID),
              isSafeRequirementLiteral(bundleIdentifier)
        else {
            return false
        }
        var stagedCodeRef: SecStaticCode?
        guard SecStaticCodeCreateWithPath(stagedBundleURL as CFURL, [], &stagedCodeRef) == errSecSuccess,
              let stagedCode = stagedCodeRef,
              !isAdHocSigned(stagedCode) else {
            return false
        }
        let checkFlags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures)
        guard SecStaticCodeCheckValidityWithErrors(stagedCode, checkFlags, hostRequirement, nil) == errSecSuccess else {
            return false
        }
        let devIDRequirementString =
            "anchor apple generic and identifier \"\(bundleIdentifier)\" "
                + "and certificate 1[field.1.2.840.113635.100.6.2.6] "
                + "and certificate leaf[field.1.2.840.113635.100.6.1.13] "
                + "and certificate leaf[subject.OU] = \"\(hostTeamID)\""
        var devIDRequirementRef: SecRequirement?
        guard SecRequirementCreateWithString(devIDRequirementString as CFString, [], &devIDRequirementRef) ==
            errSecSuccess,
            let devIDRequirement = devIDRequirementRef
        else {
            return false
        }
        return SecStaticCodeCheckValidityWithErrors(stagedCode, checkFlags, devIDRequirement, nil) == errSecSuccess
    }

    private struct StagedArtifacts {
        let archiveURL: URL
        let appBundleURL: URL
    }

    private static func sparkleInstallationRootURL(bundleIdentifier: String) -> URL? {
        sparkleCacheSubdirectoryURL(bundleIdentifier: bundleIdentifier, subdirectory: "Installation")
    }

    static func sparkleCacheSubdirectoryURL(bundleIdentifier: String, subdirectory: String) -> URL? {
        guard let cachesURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let lowercased = bundleIdentifier.lowercased()
        let cacheIdentifier = problematicBundleExtensions.contains(where: { lowercased.hasSuffix($0) })
            ? bundleIdentifier + ".sparkle"
            : bundleIdentifier
        return cachesURL
            .appendingPathComponent(cacheIdentifier, isDirectory: true)
            .appendingPathComponent(sparkleBundleIdentifier, isDirectory: true)
            .appendingPathComponent(subdirectory, isDirectory: true)
    }

    private static func findStagedArtifacts(
        in installationRoot: URL,
        hostBundleURL: URL,
        bundleIdentifier: String,
        expectedVersion: HostUpdateVersionInfo,
        minimumModifiedAt: Date
    ) -> StagedArtifacts? {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let stageDirs = try? fileManager.contentsOfDirectory(
            at: installationRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let cutoff = minimumModifiedAt.addingTimeInterval(-2)
        let sortedStages = stageDirs.compactMap { url -> (URL, Date)? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true,
                  values.isSymbolicLink != true,
                  let modifiedAt = values.contentModificationDate,
                  modifiedAt >= cutoff
            else {
                return nil
            }
            return (url, modifiedAt)
        }.sorted { $0.1 > $1.1 }

        for (stageDir, _) in sortedStages {
            if let artifacts = matchArtifacts(
                inStageDirectory: stageDir,
                hostBundleURL: hostBundleURL,
                bundleIdentifier: bundleIdentifier,
                expectedVersion: expectedVersion
            ) {
                return artifacts
            }
        }
        return nil
    }

    private static func matchArtifacts(
        inStageDirectory stageDir: URL,
        hostBundleURL: URL,
        bundleIdentifier: String,
        expectedVersion: HostUpdateVersionInfo
    ) -> StagedArtifacts? {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let entries = try? fileManager.contentsOfDirectory(
            at: stageDir,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return nil
        }
        var regularFiles: [URL] = []
        var subdirectories: [URL] = []
        for entry in entries where entry.lastPathComponent != ".DS_Store" {
            guard let values = try? entry.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true
            else {
                continue
            }
            if values.isRegularFile == true {
                regularFiles.append(entry)
            } else if values.isDirectory == true {
                subdirectories.append(entry)
            }
        }
        guard regularFiles.count == 1,
              let archiveURL = regularFiles.first,
              subdirectories.count == 1,
              let extractDir = subdirectories.first,
              let appBundleURL = resolveUniqueSparkleAppBundle(
                  in: extractDir,
                  hostBundleURL: hostBundleURL,
                  bundleIdentifier: bundleIdentifier,
                  expectedVersion: expectedVersion
              )
        else {
            return nil
        }
        return StagedArtifacts(archiveURL: archiveURL, appBundleURL: appBundleURL)
    }

    static func resolveUniqueSparkleAppBundle(
        in directory: URL,
        hostBundleURL: URL,
        bundleIdentifier: String,
        expectedVersion: HostUpdateVersionInfo
    ) -> URL? {
        let matchNames = sparkleBundleMatchNames(for: hostBundleURL)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return nil
        }
        var candidates: [(url: URL, isDirectory: Bool)] = []
        for case let entryURL as URL in enumerator {
            guard let values = try? entryURL.resourceValues(forKeys: Set(keys)) else {
                continue
            }
            let isDir = values.isDirectory == true
            if values.isSymbolicLink == true || values.isAliasFile == true {
                if isDir {
                    enumerator.skipDescendants()
                }
                continue
            }
            let ext = entryURL.pathExtension.lowercased()
            let matchesName = matchNames.contains(entryURL.lastPathComponent)
            let isPackage = ext == "pkg" || ext == "mpkg"
            let isApp = ext == "app"
            let matchesID = isDir && readBundleIdentifiers(at: entryURL).contains(bundleIdentifier)
            if matchesName || isPackage || isApp || matchesID {
                candidates.append((entryURL, isDir))
                if isDir, isApp, bundleMatchesExpected(
                    entryURL,
                    bundleIdentifier: bundleIdentifier,
                    expectedVersion: expectedVersion
                ) {
                    enumerator.skipDescendants()
                }
            }
        }
        guard candidates.count == 1,
              let single = candidates.first,
              single.isDirectory,
              single.url.pathExtension.lowercased() == "app",
              !hasHiddenPathComponent(single.url, relativeTo: directory),
              bundleMatchesExpected(single.url, bundleIdentifier: bundleIdentifier, expectedVersion: expectedVersion)
        else {
            return nil
        }
        return single.url
    }

    private static func hasHiddenPathComponent(_ candidate: URL, relativeTo root: URL) -> Bool {
        let rootParts = root.standardizedFileURL.pathComponents
        let candidateParts = candidate.standardizedFileURL.pathComponents
        guard candidateParts.count > rootParts.count else {
            return true
        }
        return candidateParts[rootParts.count...].contains { $0.hasPrefix(".") }
    }

    private static func sparkleBundleMatchNames(for hostBundleURL: URL) -> Set<String> {
        var names: Set<String> = []
        if !hostBundleURL.lastPathComponent.isEmpty {
            names.insert(hostBundleURL.lastPathComponent)
        }
        let ext = hostBundleURL.pathExtension
        let addName: (String) -> Void = { raw in
            guard !raw.isEmpty else { return }
            names.insert(ext.isEmpty ? raw : "\(raw).\(ext)")
        }
        let displayName = (FileManager.default.displayName(atPath: hostBundleURL.path) as NSString)
            .deletingPathExtension
        addName(displayName)
        let infoURL = hostBundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)
        if let data = try? Data(contentsOf: infoURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            for key in ["SUBundleName", "CFBundleDisplayName", "CFBundleName"] {
                if let value = plist[key] as? String {
                    addName(value)
                }
            }
        }
        return names
    }

    private static func readBundleIdentifiers(at bundleURL: URL) -> Set<String> {
        var ids: Set<String> = []
        if let id = Bundle(url: bundleURL)?.bundleIdentifier, !id.isEmpty {
            ids.insert(id)
        }
        let infoURLs = [
            bundleURL.appendingPathComponent("Contents/Info.plist", isDirectory: false),
            bundleURL.appendingPathComponent("Info.plist", isDirectory: false)
        ]
        for infoURL in infoURLs {
            if let data = try? Data(contentsOf: infoURL),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let id = plist["CFBundleIdentifier"] as? String,
               !id.isEmpty {
                ids.insert(id)
            }
        }
        return ids
    }

    static func bundleMatchesExpected(
        _ bundleURL: URL,
        bundleIdentifier: String,
        expectedVersion: HostUpdateVersionInfo
    ) -> Bool {
        let infoURL = bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = plist["CFBundleIdentifier"] as? String,
              let shortVersion = plist["CFBundleShortVersionString"] as? String,
              let buildVersion = plist["CFBundleVersion"] as? String
        else {
            return false
        }
        if let loadedBundle = Bundle(url: bundleURL) {
            guard loadedBundle.bundleIdentifier == bundleIdentifier,
                  loadedBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                  == expectedVersion.version,
                  loadedBundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == expectedVersion.build
            else {
                return false
            }
        }
        return id == bundleIdentifier
            && shortVersion == expectedVersion.version
            && buildVersion == expectedVersion.build
    }

    private static func teamIdentifier(for code: SecStaticCode) -> String? {
        var infoRef: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any]
        else {
            return nil
        }
        return info[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private static func isAdHocSigned(_ code: SecStaticCode) -> Bool {
        var infoRef: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any],
              let rawFlags = info[kSecCodeInfoFlags as String] as? UInt32
        else {
            return true
        }
        return (rawFlags & SecCodeSignatureFlags.adhoc.rawValue) != 0
    }

    private static func isSafeRequirementLiteral(_ value: String) -> Bool {
        !value.isEmpty && value.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "-"
        }
    }
}
