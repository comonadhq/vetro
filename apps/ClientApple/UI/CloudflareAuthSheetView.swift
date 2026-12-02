import SwiftUI

struct CloudflareAuthSheetView: View {
    let store: WorkspaceStore
    let hostname: String
    let onCredentialsUpdated: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isBusy = false
    @State private var hasStoredCredentials = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Cloudflare Tunnel Host") {
                    Text(hostname)
                        .font(.caption.monospaced())
                }
                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                serviceTokenSection
                webSignInSection
                if hasStoredCredentials {
                    Section {
                        Button("Clear Saved Credentials", role: .destructive) {
                            clearCredentials()
                        }
                        .disabled(isBusy)
                    }
                }
            }
            .navigationTitle("Cloudflare Access")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: hostname) {
                await loadExisting()
            }
        }
    }

    private var serviceTokenSection: some View {
        Section("Service Token (Recommended)") {
            TextField("CF-Access-Client-Id", text: $clientID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("CF-Access-Client-Secret", text: $clientSecret)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save Service Token") {
                saveServiceToken()
            }
            .disabled(
                isBusy
                    || clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
        }
    }

    private var webSignInSection: some View {
        Section("Browser Sign-In (Email Policy)") {
            Button(isBusy ? "Signing In..." : "Sign In with Cloudflare Access") {
                startWebSignIn()
            }
            .disabled(isBusy)
        }
    }

    private func loadExisting() async {
        let existing = await store.storedCloudflareCredential(forHostname: hostname)
        hasStoredCredentials = existing != nil
        switch existing {
        case let .serviceToken(id, secret):
            clientID = id
            clientSecret = secret
            statusMessage = "Service Token saved in Keychain."
        case .accessJWT:
            statusMessage = "Cloudflare Access browser session token saved in Keychain."
        case nil:
            statusMessage = nil
        }
    }

    private func saveServiceToken() {
        errorMessage = nil
        statusMessage = nil
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await store.saveCloudflareServiceToken(
                    clientID: clientID,
                    clientSecret: clientSecret,
                    forHostname: hostname
                )
                hasStoredCredentials = true
                statusMessage = "Service Token saved in Keychain."
                onCredentialsUpdated()
            } catch {
                errorMessage = "Could not save Service Token."
            }
        }
    }

    private func startWebSignIn() {
        errorMessage = nil
        statusMessage = nil
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                _ = try await store.signInToCloudflareAccessWeb(hostname: hostname)
                hasStoredCredentials = true
                statusMessage = "Cloudflare Access sign-in complete."
                onCredentialsUpdated()
            } catch let signInError as CloudflareWebSignInError {
                errorMessage = signInError.userMessage
            } catch {
                errorMessage = "\(error)"
            }
        }
    }

    private func clearCredentials() {
        errorMessage = nil
        statusMessage = nil
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await store.clearCloudflareAuth(forHostname: hostname)
                clientID = ""
                clientSecret = ""
                hasStoredCredentials = false
                statusMessage = "Saved credentials cleared."
                onCredentialsUpdated()
            } catch {
                errorMessage = "Could not clear saved credentials."
            }
        }
    }
}
