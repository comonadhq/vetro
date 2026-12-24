import AuthenticationServices
import CryptoNoise
import Foundation
import Security
import TransportCore
import UIKit

enum CloudflareWebSignInError: Error, Equatable, Sendable {
    case invalidHostname
    case cancelled
    case missingToken
    case nonceMismatch
    case sessionFailed(String)

    var userMessage: LocalizedStringResource {
        switch self {
        case .invalidHostname:
            "Invalid Cloudflare Tunnel hostname."
        case .cancelled:
            "Cloudflare Access sign-in was cancelled."
        case .missingToken:
            "Cloudflare Access sign-in did not return a CF_Authorization token."
        case .nonceMismatch:
            "Cloudflare Access callback nonce did not match this sign-in session."
        case let .sessionFailed(reason):
            "Cloudflare Access sign-in failed: \(reason)"
        }
    }
}

protocol CloudflareAccessWebSignInProviding: Sendable {
    func signIn(hostname: String, callbackScheme: String) async throws(CloudflareWebSignInError) -> String
}

enum CloudflareAccessWebSignInParser {
    static let defaultCallbackScheme = "vetro"

    static func generateNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return NoiseEncoding.encodeBase64URL(Data(bytes))
    }

    static func buildSignInURL(
        hostname: String,
        callbackScheme: String = defaultCallbackScheme,
        nonce: String
    ) throws(CloudflareWebSignInError) -> URL {
        let trimmed = hostname.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let plainName = trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
        guard let validated = CloudflareHostname(validating: plainName), validated.rawValue == plainName else {
            throw .invalidHostname
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = validated.rawValue
        components.path = "/v1/auth/callback"
        components.queryItems = [
            URLQueryItem(name: "redirect", value: "\(callbackScheme)://cf-access-callback"),
            URLQueryItem(name: "nonce", value: nonce)
        ]
        guard let url = components.url else {
            throw .invalidHostname
        }
        return url
    }

    static func extractJWT(
        from callbackURL: URL,
        expectedNonce: String
    ) throws(CloudflareWebSignInError) -> String {
        guard let fragment = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.fragment,
              let items = URLComponents(string: "https://fragment.invalid?\(fragment)")?.queryItems
        else {
            throw .missingToken
        }
        guard onlyValue(of: "nonce", in: items) == expectedNonce else {
            throw .nonceMismatch
        }
        guard let token = onlyValue(of: "cf_authorization", in: items), isPlausibleJWT(token) else {
            throw .missingToken
        }
        return token
    }

    private static func onlyValue(of name: String, in items: [URLQueryItem]) -> String? {
        let matches = items.filter { $0.name == name }
        return matches.count == 1 ? matches.first?.value : nil
    }

    static func isPlausibleJWT(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { !$0.isEmpty }
    }
}

@MainActor
private final class KeyWindowPresentationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: UIWindow

    init(window: UIWindow) {
        self.window = window
    }

    func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
    }

    static func activeWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyWindow = scenes.flatMap(\.windows).first(where: { $0.isKeyWindow }) {
            return keyWindow
        }
        return scenes.first.map { UIWindow(windowScene: $0) }
    }
}

struct SystemCloudflareWebSignIn: CloudflareAccessWebSignInProviding {
    func signIn(
        hostname: String,
        callbackScheme: String = CloudflareAccessWebSignInParser.defaultCallbackScheme
    ) async throws(CloudflareWebSignInError) -> String {
        let nonce = CloudflareAccessWebSignInParser.generateNonce()
        let signInURL = try CloudflareAccessWebSignInParser.buildSignInURL(
            hostname: hostname,
            callbackScheme: callbackScheme,
            nonce: nonce
        )
        let callbackURL: URL = try await startSession(url: signInURL, callbackScheme: callbackScheme)
        return try CloudflareAccessWebSignInParser.extractJWT(from: callbackURL, expectedNonce: nonce)
    }

    @MainActor
    static func makeSession(
        url: URL,
        callbackScheme: String,
        completionHandler: @escaping ASWebAuthenticationSession.CompletionHandler
    ) -> ASWebAuthenticationSession {
        let session = ASWebAuthenticationSession(
            url: url,
            callback: .customScheme(callbackScheme),
            completionHandler: completionHandler
        )
        session.prefersEphemeralWebBrowserSession = true
        return session
    }

    @MainActor
    private func startSession(
        url: URL,
        callbackScheme: String
    ) async throws(CloudflareWebSignInError) -> URL {
        guard let activeWindow = KeyWindowPresentationAnchor.activeWindow() else {
            throw .sessionFailed("No active window available for Cloudflare Access sign-in.")
        }
        let anchor = KeyWindowPresentationAnchor(window: activeWindow)
        var retainedSession: ASWebAuthenticationSession?
        defer {
            withExtendedLifetime(retainedSession) {}
            retainedSession = nil
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                let session = Self.makeSession(url: url, callbackScheme: callbackScheme) { callbackURL, error in
                    if let callbackURL {
                        continuation.resume(returning: callbackURL)
                        return
                    }
                    if let authError = error as? ASWebAuthenticationSessionError,
                       authError.code == .canceledLogin {
                        continuation.resume(throwing: CloudflareWebSignInError.cancelled)
                        return
                    }
                    let description = error?.localizedDescription ?? "unknown authentication error"
                    continuation.resume(throwing: CloudflareWebSignInError.sessionFailed(description))
                }
                session.presentationContextProvider = anchor
                retainedSession = session
                if !session.start() {
                    retainedSession = nil
                    continuation.resume(
                        throwing: CloudflareWebSignInError.sessionFailed("could not start web authentication")
                    )
                }
            }
        } catch let error as CloudflareWebSignInError {
            throw error
        } catch {
            throw .sessionFailed("\(error)")
        }
    }
}
