import AuthenticationServices
import Foundation
import UIKit

enum CloudflareWebSignInError: Error, Equatable, Sendable {
    case invalidHostname
    case cancelled
    case missingToken
    case sessionFailed(String)

    var userMessage: String {
        switch self {
        case .invalidHostname:
            "Invalid Cloudflare Tunnel hostname."
        case .cancelled:
            "Cloudflare Access sign-in was cancelled."
        case .missingToken:
            "Cloudflare Access sign-in did not return a CF_Authorization token."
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

    static func buildSignInURL(
        hostname: String,
        callbackScheme: String = defaultCallbackScheme
    ) throws(CloudflareWebSignInError) -> URL {
        let trimmed = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains(" ") else {
            throw .invalidHostname
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = trimmed
        components.path = "/cdn-cgi/access/login"
        components.queryItems = [
            URLQueryItem(name: "redirect_url", value: "\(callbackScheme)://cf-access-callback")
        ]
        guard let url = components.url else {
            throw .invalidHostname
        }
        return url
    }

    static func extractJWT(from callbackURL: URL) throws(CloudflareWebSignInError) -> String {
        if let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) {
            if let token = extractToken(from: components.queryItems) {
                return token
            }
            if let fragment = components.fragment,
               let fragmentComponents = URLComponents(string: "https://fragment.invalid?\(fragment)"),
               let token = extractToken(from: fragmentComponents.queryItems) {
                return token
            }
        }
        throw .missingToken
    }

    private static func extractToken(from queryItems: [URLQueryItem]?) -> String? {
        guard let queryItems else {
            return nil
        }
        let candidateNames: Set = ["cf_authorization", "token", "jwt"]
        for item in queryItems {
            guard candidateNames.contains(item.name.lowercased()),
                  let value = item.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  isPlausibleJWT(value)
            else {
                continue
            }
            return value
        }
        return nil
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
        let signInURL = try CloudflareAccessWebSignInParser.buildSignInURL(
            hostname: hostname,
            callbackScheme: callbackScheme
        )
        let callbackURL: URL = try await startSession(url: signInURL, callbackScheme: callbackScheme)
        return try CloudflareAccessWebSignInParser.extractJWT(from: callbackURL)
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
        do {
            return try await withCheckedThrowingContinuation { continuation in
                let session = ASWebAuthenticationSession(
                    url: url,
                    callback: .customScheme(callbackScheme)
                ) { callbackURL, error in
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
                session.prefersEphemeralWebBrowserSession = false
                if !session.start() {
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
