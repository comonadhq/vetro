import Foundation
import NetworkAdapters

extension WorkspaceStore {
    func bumpCloudflareOrphanClearEpoch(for hostnames: [String]) {
        for hostname in hostnames {
            cloudflareOrphanClearEpoch[hostname, default: 0] &+= 1
        }
    }

    func enqueueHostKeychainOperation<T: Sendable, E: Error>(
        _ operation: @escaping @MainActor () async throws(E) -> T
    ) async throws(E) -> T {
        let previous = hostKeychainTail
        hostKeychainGeneration &+= 1
        let generation = hostKeychainGeneration
        let task = Task<Result<T, E>, Never> { @MainActor in
            await previous?.value
            do throws(E) {
                let value = try await operation()
                return .success(value)
            } catch {
                return .failure(error)
            }
        }
        hostKeychainTail = Task { @MainActor in
            _ = await task.value
        }
        let outcome = await task.value
        if hostKeychainGeneration == generation {
            hostKeychainTail = nil
        }
        return try outcome.get()
    }

    func cloudflareAuth(forHostname hostname: String) async -> CloudflareTunnelAuth {
        await cloudflareAuthStore.auth(forHostname: hostname)
    }

    func signedInTunnels(of host: PairedHostRecord) async -> Set<String> {
        var signedIn: Set<String> = []
        for hostname in host.cloudflareNamedHostnames
            where await storedCloudflareCredential(forHostname: hostname) != nil {
            signedIn.insert(hostname)
        }
        return signedIn
    }

    func storedCloudflareCredential(forHostname hostname: String) async -> StoredCloudflareCredential? {
        await cloudflareAuthStore.storedCredential(forHostname: hostname)
    }

    func saveCloudflareServiceToken(
        clientID: String,
        clientSecret: String,
        forHostname hostname: String
    ) async throws(ClientKeychainError) {
        let normalized = CloudflareAuthStore.normalizeHostname(hostname)
        let startedEpoch = cloudflareOrphanClearEpoch[normalized, default: 0]
        try await enqueueHostKeychainOperation { () async throws(ClientKeychainError) in
            guard self.cloudflareOrphanClearEpoch[normalized, default: 0] == startedEpoch else {
                throw .writeFailed("Paired Mac was removed before saving Cloudflare Access credentials.")
            }
            try await self.cloudflareAuthStore.saveServiceToken(
                clientID: clientID,
                clientSecret: clientSecret,
                forHostname: hostname
            )
        }
        checkMacsAfterSignIn(to: hostname)
    }

    func saveCloudflareAccessJWT(_ jwt: String, forHostname hostname: String) async throws(ClientKeychainError) {
        let normalized = CloudflareAuthStore.normalizeHostname(hostname)
        let startedEpoch = cloudflareOrphanClearEpoch[normalized, default: 0]
        try await enqueueHostKeychainOperation { () async throws(ClientKeychainError) in
            guard self.cloudflareOrphanClearEpoch[normalized, default: 0] == startedEpoch else {
                throw .writeFailed("Paired Mac was removed before saving Cloudflare Access credentials.")
            }
            try await self.cloudflareAuthStore.saveAccessJWT(jwt, forHostname: hostname)
        }
        checkMacsAfterSignIn(to: hostname)
    }

    func clearCloudflareAuth(forHostname hostname: String) async throws(ClientKeychainError) {
        try await enqueueHostKeychainOperation { () async throws(ClientKeychainError) in
            try await self.cloudflareAuthStore.clearAuth(forHostname: hostname)
        }
    }

    @discardableResult
    func signInToCloudflareAccessWeb(hostname: String) async throws(CloudflareWebSignInError) -> String {
        let normalized = CloudflareAuthStore.normalizeHostname(hostname)
        let startedEpoch = cloudflareOrphanClearEpoch[normalized, default: 0]
        let jwt = try await cloudflareWebSignIn.signIn(
            hostname: hostname,
            callbackScheme: CloudflareAccessWebSignInParser.defaultCallbackScheme
        )
        try await enqueueHostKeychainOperation { () async throws(CloudflareWebSignInError) in
            guard self.cloudflareOrphanClearEpoch[normalized, default: 0] == startedEpoch else {
                throw .cancelled
            }
            do {
                try await self.cloudflareAuthStore.saveAccessJWT(jwt, forHostname: hostname)
            } catch {
                throw .sessionFailed("Could not save Cloudflare Access token to Keychain.")
            }
        }
        checkMacsAfterSignIn(to: hostname)
        return jwt
    }

    func removeHost(_ record: PairedHostRecord) async {
        let didRemove = await enqueueHostKeychainOperation { () async -> Bool in
            await self.performHostRemovalKeychainSteps(record)
        }
        guard didRemove else {
            return
        }
        if activeConnectedHostPublicKeyHex == record.publicKeyHex {
            await disconnect(reason: "host removed")
        }
        history.forget(record.publicKeyHex)
        forgetMac(record.publicKeyHex)
        if let attempt = pendingConnectAttempt, attempt.hostPublicKeyHex == record.publicKeyHex {
            await cancelPendingConnect(token: attempt.token, reason: "host removed")
        }
        await loadPairedHosts()
        await syncWidgetSnapshotsSerialized()
    }

    private func performHostRemovalKeychainSteps(_ record: PairedHostRecord) async -> Bool {
        lastErrorMessage = nil
        let existingHosts: [PairedHostRecord]
        do {
            existingHosts = try await hostStore.loadHosts()
        } catch {
            showProblem("This device could not remove the Mac. Unlock this device, then try again.", causedBy: error)
            return false
        }
        let orphaned = CloudflareAuthStore.orphanedHostnames(
            removingHostPublicKeyHex: record.publicKeyHex,
            from: existingHosts
        )
        if !orphaned.isEmpty {
            do {
                try await cloudflareAuthStore.clearAuth(forHostnames: orphaned)
            } catch {
                showProblem(
                    "This device could not delete the saved sign-in. Unlock it, then try again.",
                    causedBy: error
                )
                return false
            }
        }
        do {
            try await hostStore.removeHost(publicKeyHex: record.publicKeyHex)
        } catch {
            bumpCloudflareOrphanClearEpoch(for: orphaned)
            showProblem("This device could not remove the Mac. Unlock this device, then try again.", causedBy: error)
            return false
        }
        bumpCloudflareOrphanClearEpoch(for: orphaned)
        macUnlockAuthenticator.deleteBiometricToken(forHostPublicKeyHex: record.publicKeyHex)
        pairedHosts.removeAll { $0.publicKeyHex == record.publicKeyHex }
        forgetShortcutKeys(hostKey: record.publicKeyHex)
        DeviceDisplayPreference.remove(hostKey: record.publicKeyHex, from: productivityConfig.toolbarDefaults)
        ScreenSetupPreference.remove(hostKey: record.publicKeyHex, from: productivityConfig.toolbarDefaults)
        MacDeviceKind.forget(record)
        changeStart { $0.forget(record.publicKeyHex) }
        cancelPendingWake(forHostPublicKeyHex: record.publicKeyHex)
        cancelPowerActions(forHostPublicKeyHex: record.publicKeyHex)
        if failoverTargetHost?.publicKeyHex == record.publicKeyHex { cancelFailover() }
        if productivity.returnMac?.publicKeyHex == record.publicKeyHex { productivity.returnMac = nil }
        return true
    }
}
