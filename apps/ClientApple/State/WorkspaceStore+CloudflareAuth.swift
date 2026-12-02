import Foundation
import NetworkAdapters

extension WorkspaceStore {
    func cloudflareAuth(forHostname hostname: String) async -> CloudflareTunnelAuth {
        await cloudflareAuthStore.auth(forHostname: hostname)
    }

    func storedCloudflareCredential(forHostname hostname: String) async -> StoredCloudflareCredential? {
        await cloudflareAuthStore.storedCredential(forHostname: hostname)
    }

    func saveCloudflareServiceToken(
        clientID: String,
        clientSecret: String,
        forHostname hostname: String
    ) async throws(ClientKeychainError) {
        try await cloudflareAuthStore.saveServiceToken(
            clientID: clientID,
            clientSecret: clientSecret,
            forHostname: hostname
        )
    }

    func saveCloudflareAccessJWT(_ jwt: String, forHostname hostname: String) async throws(ClientKeychainError) {
        try await cloudflareAuthStore.saveAccessJWT(jwt, forHostname: hostname)
    }

    func clearCloudflareAuth(forHostname hostname: String) async throws(ClientKeychainError) {
        try await cloudflareAuthStore.clearAuth(forHostname: hostname)
    }

    @discardableResult
    func signInToCloudflareAccessWeb(hostname: String) async throws(CloudflareWebSignInError) -> String {
        let jwt = try await cloudflareWebSignIn.signIn(
            hostname: hostname,
            callbackScheme: CloudflareAccessWebSignInParser.defaultCallbackScheme
        )
        do {
            try await cloudflareAuthStore.saveAccessJWT(jwt, forHostname: hostname)
        } catch {
            throw .sessionFailed("Could not save Cloudflare Access token to Keychain.")
        }
        return jwt
    }
}
