import Foundation
import CryptoKit
import AppKit

/// The OAuth client you create in Google Cloud Console (type: Desktop app).
struct GoogleCredentials: Equatable, Sendable {
    var clientID = ""
    var clientSecret = ""

    var isComplete: Bool { !clientID.isEmpty && !clientSecret.isEmpty }

    private static let clientIDKey = "googleClientID"
    private static let secretKey = "googleClientSecret"

    static func load() -> GoogleCredentials {
        GoogleCredentials(clientID: UserDefaults.standard.string(forKey: clientIDKey) ?? "",
                          clientSecret: Keychain.get(secretKey) ?? "")
    }

    /// Parses the `client_secret_….json` file Google Cloud Console offers for download.
    static func fromGoogleJSON(_ data: Data) -> GoogleCredentials? {
        struct Client: Decodable { let client_id: String; let client_secret: String }
        struct File: Decodable { let installed: Client?; let web: Client? }
        guard let file = try? JSONDecoder().decode(File.self, from: data),
              let client = file.installed ?? file.web else { return nil }
        return GoogleCredentials(clientID: client.client_id, clientSecret: client.client_secret)
    }

    func save() {
        UserDefaults.standard.set(clientID, forKey: Self.clientIDKey)
        if clientSecret.isEmpty { Keychain.remove(Self.secretKey) } else { Keychain.set(clientSecret, for: Self.secretKey) }
    }
}

enum GoogleAuthError: LocalizedError {
    case denied(String)
    case stateMismatch
    case timedOut
    case tokenRequest(String)
    case signedOut

    var errorDescription: String? {
        switch self {
        case .denied(let reason): return "Google sign-in was not completed (\(reason))."
        case .stateMismatch: return "Google sign-in response didn't match the request. Please try again."
        case .timedOut: return "Google sign-in timed out. Please try again."
        case .tokenRequest(let message): return "Google rejected the sign-in: \(message)"
        case .signedOut: return "Your Google session expired. Please sign in again."
        }
    }
}

/// Google OAuth 2.0 for installed apps: PKCE + loopback redirect, read-only Calendar scope.
actor GoogleAuth {
    static let scope = "https://www.googleapis.com/auth/calendar.readonly"
    private static let refreshTokenKey = "googleRefreshToken"
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!

    private var accessToken: String?
    private var expiry = Date.distantPast

    nonisolated static var hasRefreshToken: Bool { Keychain.get(refreshTokenKey) != nil }

    func signIn(credentials: GoogleCredentials) async throws {
        let verifier = Self.randomURLSafe(byteCount: 48)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        let state = Self.randomURLSafe(byteCount: 16)

        let server = try LoopbackServer()
        defer { server.stop() }
        let port = try await server.start()
        let redirect = "http://127.0.0.1:\(port)"

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            .init(name: "client_id", value: credentials.clientID),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: Self.scope),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent"),
        ]
        let authURL = components.url!
        await MainActor.run { _ = NSWorkspace.shared.open(authURL) }

        let params = try await server.waitForCallback()
        if let error = params["error"] { throw GoogleAuthError.denied(error) }
        guard params["state"] == state, let code = params["code"] else { throw GoogleAuthError.stateMismatch }

        let tokens = try await requestTokens([
            "code": code,
            "client_id": credentials.clientID,
            "client_secret": credentials.clientSecret,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirect,
        ])
        guard let refresh = tokens.refresh_token else {
            throw GoogleAuthError.tokenRequest("No refresh token was returned. Remove Dr. Crane at myaccount.google.com/permissions and try again.")
        }
        Keychain.set(refresh, for: Self.refreshTokenKey)
        store(tokens)
    }

    func validAccessToken(credentials: GoogleCredentials) async throws -> String {
        if let accessToken, expiry > Date().addingTimeInterval(60) { return accessToken }
        guard let refresh = Keychain.get(Self.refreshTokenKey) else { throw GoogleAuthError.signedOut }
        do {
            let tokens = try await requestTokens([
                "refresh_token": refresh,
                "client_id": credentials.clientID,
                "client_secret": credentials.clientSecret,
                "grant_type": "refresh_token",
            ])
            store(tokens)
            guard let token = tokens.access_token else { throw GoogleAuthError.signedOut }
            return token
        } catch GoogleAuthError.tokenRequest(let message) where message.contains("invalid_grant") {
            signOutLocally()
            throw GoogleAuthError.signedOut
        }
    }

    func signOut() async {
        if let refresh = Keychain.get(Self.refreshTokenKey) {
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("token=\(refresh)".utf8)
            _ = try? await URLSession.shared.data(for: request)
        }
        signOutLocally()
    }

    private func signOutLocally() {
        Keychain.remove(Self.refreshTokenKey)
        accessToken = nil
        expiry = .distantPast
    }

    private func store(_ tokens: TokenResponse) {
        accessToken = tokens.access_token
        expiry = Date().addingTimeInterval(tokens.expires_in ?? 0)
    }

    private struct TokenResponse: Decodable {
        let access_token: String?
        let expires_in: Double?
        let refresh_token: String?
        let error: String?
        let error_description: String?
    }

    private func requestTokens(_ form: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data(form.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&").utf8)

        let (data, _) = try await URLSession.shared.data(for: request)
        let response = try JSONDecoder().decode(TokenResponse.self, from: data)
        if let error = response.error {
            throw GoogleAuthError.tokenRequest([error, response.error_description].compactMap { $0 }.joined(separator: ": "))
        }
        return response
    }

    private static func randomURLSafe(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return Data(bytes).base64URLEncoded
    }
}

private extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
