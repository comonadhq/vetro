import SwiftUI

struct CloudflareAuthSheetView: View {
    let store: WorkspaceStore
    let hostname: String
    let onCredentialsUpdated: () -> Void
    var onBack: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var statusMessage: LocalizedStringResource?
    @State private var errorMessage: LocalizedStringResource?
    @State private var isBusy = false
    @State private var storedCredential: StoredCloudflareCredential?

    private var hasStoredCredentials: Bool {
        storedCredential != nil
    }

    private var isBrowserSignedIn: Bool {
        if case .accessJWT = storedCredential {
            return true
        }
        return false
    }

    var body: some View {
        KitSheet(title: "Cloudflare Sign-In", onBack: onBack, onClose: { dismiss() }, content: {
            KitScrollPage {
                KitSection(header: "Address") {
                    KitRow(glyph: KitRowGlyph(systemImage: "cloud.fill", tint: .indigo), verbatimTitle: hostname)
                        .monospaced()
                    if let statusMessage {
                        KitRow(glyph: KitRowGlyph(systemImage: "checkmark", tint: .green), title: statusMessage)
                    }
                    if let errorMessage {
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .red),
                            title: errorMessage
                        )
                    }
                }
                serviceTokenSection
                webSignInSection
                if hasStoredCredentials {
                    KitCard {
                        KitActionRow(title: "Clear Saved Credentials", role: .destructive) {
                            clearCredentials()
                        }
                        .disabled(isBusy)
                    }
                }
                KitFooter(text: """
                Cloudflare gets your sign-in and carries the connection to your Mac. \
                It cannot read the picture or your keys. Vetro is not made by Cloudflare.
                """)
            }
        })
        .onChange(of: clientID) { store.leftPages.cloudflareClientIDs[hostname] = clientID }
        .task(id: hostname) {
            await loadExisting()
        }
    }

    private var serviceTokenSection: some View {
        KitSection(header: "Service Token", footer: "Recommended. This device keeps the Service Token safe.") {
            KitFieldRow(title: "Client ID") {
                TextField("CF-Access-Client-Id", text: $clientID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            KitFieldRow(title: "Secret") {
                SecureField("CF-Access-Client-Secret", text: $clientSecret)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            KitActionRow(title: "Save Service Token") {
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
        let title: LocalizedStringResource = if isBusy {
            "Signing In..."
        } else if isBrowserSignedIn {
            "Sign In Again"
        } else {
            "Sign In with Cloudflare Access"
        }
        return KitSection(header: "Browser Sign-In", footer: "Use this when Cloudflare asks for your email.") {
            KitActionRow(title: title) {
                startWebSignIn()
            }
            .disabled(isBusy)
        }
    }

    private func loadExisting() async {
        let existing = await store.storedCloudflareCredential(forHostname: hostname)
        let draft = store.leftPages.cloudflareClientIDs[hostname]
        storedCredential = existing
        switch existing {
        case let .serviceToken(id, secret):
            let isEdited = draft.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) != id } ?? false
            clientID = isEdited ? draft ?? id : id
            clientSecret = isEdited ? "" : secret
            statusMessage = "The Service Token is saved on this device."
        case .accessJWT:
            clientID = draft ?? clientID
            statusMessage = "You are signed in to Cloudflare."
        case nil:
            clientID = draft ?? clientID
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
                storedCredential = .serviceToken(clientID: clientID, clientSecret: clientSecret)
                statusMessage = "The Service Token is saved on this device."
                onCredentialsUpdated()
            } catch {
                errorMessage = "This device could not save the Service Token. Unlock this device, then try again."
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
                let jwt = try await store.signInToCloudflareAccessWeb(hostname: hostname)
                storedCredential = .accessJWT(jwt)
                statusMessage = "Cloudflare Access sign-in complete."
                onCredentialsUpdated()
            } catch let signInError as CloudflareWebSignInError {
                store.noteSupportDetail(signInError)
                errorMessage = signInError.userMessage
            } catch {
                store.noteSupportDetail(error)
                errorMessage = "Cloudflare did not finish the sign-in. Try again."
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
                storedCredential = nil
                statusMessage = "Saved credentials cleared."
                onCredentialsUpdated()
            } catch {
                errorMessage = "This device could not delete the saved sign-in. Unlock it, then try again."
            }
        }
    }
}
