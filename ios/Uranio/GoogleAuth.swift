import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

/// OAuth de Google con PKCE, sin librerías. El ID de cliente se inyecta al compilar.
@MainActor
final class GoogleAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let scopes = [
        "https://www.googleapis.com/auth/classroom.courses.readonly",
        "https://www.googleapis.com/auth/classroom.coursework.me",
        "https://www.googleapis.com/auth/classroom.student-submissions.me.readonly",
    ]

    private var session: ASWebAuthenticationSession?
    private var access: (token: String, expires: Date)?

    private var clientID: String {
        Bundle.main.object(forInfoDictionaryKey: "GoogleClientID") as? String ?? ""
    }

    var isSignedIn: Bool { Keychain.read("google.refresh") != nil }

    func signIn() async throws {
        guard !clientID.isEmpty else { throw AppError("Esta compilación no trae el ID de cliente de Google.") }
        let scheme = clientID.split(separator: ".").reversed().joined(separator: ".")
        let redirect = "\(scheme):/oauth2redirect"
        let verifier = Self.random()
        let state = Self.random()

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
        ]

        let callback = try await authenticate(components.url!, scheme: scheme)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        guard value("state") == state, let code = value("code") else {
            throw AppError(value("error") ?? "Google no devolvió el permiso.")
        }
        try await requestToken([
            "grant_type": "authorization_code",
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": redirect,
        ])
    }

    func signOut() {
        access = nil
        Keychain.delete("google.refresh")
    }

    func accessToken() async throws -> String {
        if let access, access.expires > .now { return access.token }
        guard let refresh = Keychain.read("google.refresh") else { throw AppError("Inicia sesión con Google.") }
        try await requestToken(["grant_type": "refresh_token", "refresh_token": refresh])
        guard let access else { throw AppError("Inicia sesión con Google.") }
        return access.token
    }

    private struct TokenResponse: Decodable {
        let access_token: String?
        let expires_in: Int?
        let refresh_token: String?
        let error: String?
        let error_description: String?
    }

    private func requestToken(_ parameters: [String: String]) async throws {
        var form = URLComponents()
        form.queryItems = parameters.merging(["client_id": clientID]) { a, _ in a }
            .map { URLQueryItem(name: $0.key, value: $0.value) }

        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)

        let (data, _) = try await URLSession.shared.data(for: request)
        let response = try JSONDecoder().decode(TokenResponse.self, from: data)
        if response.error == "invalid_grant" { Keychain.delete("google.refresh") }
        guard let token = response.access_token else {
            throw AppError(response.error_description ?? response.error ?? "Google rechazó la sesión.")
        }
        access = (token, Date.now.addingTimeInterval(TimeInterval((response.expires_in ?? 3600) - 60)))
        if let refresh = response.refresh_token { Keychain.write("google.refresh", refresh) }
    }

    private func authenticate(_ url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else {
                    continuation.resume(throwing: error ?? AppError("Inicio de sesión cancelado."))
                }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() {
                continuation.resume(throwing: AppError("No se pudo abrir la pantalla de Google."))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first ?? ASPresentationAnchor()
    }

    private static func random() -> String {
        base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "uranio",
         kSecAttrAccount as String: key]
    }

    static func write(_ key: String, _ value: String) {
        delete(key)
        var item = query(key)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        var item = query(key)
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
