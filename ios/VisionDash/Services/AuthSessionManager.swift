import Foundation
import Security
import Combine

enum AuthSessionState: Equatable {
    case idle
    case authenticating
    case authenticated(sessionId: String)
    case headerOnlyFallback(String)
    case failed(String)

    var label: String {
        switch self {
        case .idle:
            return "En attente"
        case .authenticating:
            return "Authentification…"
        case .authenticated(let sessionId):
            let shortID = sessionId.count > 10 ? "\(sessionId.prefix(10))…" : sessionId
            return "Session active (\(shortID))"
        case .headerOnlyFallback(let reason):
            return reason
        case .failed(let reason):
            return "Échec : \(reason)"
        }
    }

    var isAuthenticated: Bool {
        if case .authenticated = self {
            return true
        }
        return false
    }
}

@MainActor
final class AuthSessionManager: ObservableObject {
    private static let authEnabledDefaultsKey = "visiondash.authEnabled.v2"
    private static let clientUIDDefaultsKey = "visiondash.clientUID"
    private static let keychainService = "org.visiondash.ios.auth"
    private static let usernameAccount = "username"
    private static let passwordAccount = "password"

    @Published var authEnabled: Bool {
        didSet {
            UserDefaults.standard.set(authEnabled, forKey: Self.authEnabledDefaultsKey)
        }
    }

    @Published var username: String
    @Published var password: String
    @Published private(set) var state: AuthSessionState = .idle
    @Published private(set) var sessionId: String?
    @Published private(set) var lastHeartbeatAt: Date?

    private var heartbeatTask: Task<Void, Never>?
    private var resolvedCookiePair: String?

    init() {
        let enabled = UserDefaults.standard.object(forKey: Self.authEnabledDefaultsKey) as? Bool ?? false
        self.authEnabled = enabled
        self.username = Self.readKeychainString(account: Self.usernameAccount) ?? "admin"
        self.password = Self.readKeychainString(account: Self.passwordAccount) ?? "admin"
    }

    var clientUID: String {
        if let stored = UserDefaults.standard.string(forKey: Self.clientUIDDefaultsKey), !stored.isEmpty {
            return stored
        }
        let generated = "VD" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
        UserDefaults.standard.set(generated, forKey: Self.clientUIDDefaultsKey)
        return generated
    }

    var authorizationHeaderValue: String? {
        guard authEnabled, !username.isEmpty else { return nil }
        let raw = "\(username):\(password)"
        return "Basic \(Data(raw.utf8).base64EncodedString())"
    }

    var cookieHeaderValue: String? {
        resolvedCookiePair ?? sessionId.map { "SessionID=\($0)" }
    }

    func saveCredentials(username: String, password: String) {
        self.username = username
        self.password = password
        Self.saveKeychainString(username, account: Self.usernameAccount)
        Self.saveKeychainString(password, account: Self.passwordAccount)
        AppLogStore.record("Identifiants enregistrés (utilisateur: \(username))", category: "Auth")
    }

    func clearCredentials() {
        Self.deleteKeychainItem(account: Self.usernameAccount)
        Self.deleteKeychainItem(account: Self.passwordAccount)
        self.username = "admin"
        self.password = ""
        AppLogStore.record("Identifiants effacés du Trousseau", category: "Auth")
    }

    func establishSession(using client: DDPAIClient) async {
        stopHeartbeat()

        guard authEnabled else {
            client.sessionCookie = nil
            client.sessionIDValue = nil
            client.basicAuthHeader = nil
            sessionId = nil
            state = .headerOnlyFallback("Auth désactivée (en-tête doi-lel seul)")
            AppLogStore.record("Auth désactivée — mode en-tête doi-lel seul", category: "Auth")
            return
        }

        state = .authenticating
        client.basicAuthHeader = nil
        client.sessionCookie = nil
        client.sessionIDValue = nil
        resolvedCookiePair = nil

        do {
            let sessionResp = try await client.requestSessionID()
            var resolvedSessionId = sessionResp.sessionId
            let extractedCookiePair = DDPAIResponseParser.extractCookiePair(from: sessionResp.setCookie)

            if let cookiePair = extractedCookiePair {
                resolvedCookiePair = cookiePair
                if resolvedSessionId == nil, let eqIdx = cookiePair.firstIndex(of: "=") {
                    let val = String(cookiePair[cookiePair.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty {
                        resolvedSessionId = val
                    }
                }
            } else if let sid = resolvedSessionId, !sid.isEmpty {
                resolvedCookiePair = "SessionID=\(sid)"
            }

            guard let activeSessionId = resolvedSessionId, !activeSessionId.isEmpty else {
                sessionId = nil
                resolvedCookiePair = nil
                client.sessionCookie = nil
                client.sessionIDValue = nil
                state = .failed("Aucun acSessionId reçu")
                AppLogStore.record("API_RequestSessionID sans acSessionId", level: "WARN", category: "Auth")
                return
            }

            sessionId = activeSessionId
            client.sessionIDValue = activeSessionId
            client.sessionCookie = resolvedCookiePair ?? "SessionID=\(activeSessionId)"

            let effectiveUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
            let certResp = try await client.requestCertificate(
                username: effectiveUser.isEmpty ? "admin" : effectiveUser,
                password: password,
                uid: clientUID,
                level: 0
            )

            let errcode = Self.extractErrcode(from: certResp.rawBody)
            if let code = errcode {
                let desc = Self.describeErrcode(code)
                AppLogStore.record("API_RequestCertificate errcode=\(code) (\(desc))", category: "Auth")

                if code == 0 {
                    state = .authenticated(sessionId: activeSessionId)
                    AppLogStore.record(
                        "Session authentifiée via API_RequestCertificate (SessionID=\(activeSessionId.prefix(8))…)",
                        category: "Auth"
                    )
                    startHeartbeatLoop(using: client)
                    return
                }

                sessionId = nil
                resolvedCookiePair = nil
                client.sessionCookie = nil
                client.sessionIDValue = nil
                if code == 0x7700003e {
                    state = .failed("Identifiant ou mot de passe refusé (défaut HTTP : admin / admin)")
                } else {
                    state = .failed(desc)
                }
                return
            }

            sessionId = nil
            resolvedCookiePair = nil
            client.sessionCookie = nil
            client.sessionIDValue = nil
            state = .failed("Réponse API_RequestCertificate inattendue")
            AppLogStore.record("API_RequestCertificate sans errcode exploitable", level: "WARN", category: "Auth")
        } catch {
            sessionId = nil
            resolvedCookiePair = nil
            client.sessionCookie = nil
            client.sessionIDValue = nil
            state = .headerOnlyFallback("Mode compatibilité doi-lel (hors ligne / erreur réseau)")
            AppLogStore.record(
                "Session API indisponible (\(error.localizedDescription)) — bascule en mode compatibilité doi-lel",
                level: "WARN",
                category: "Auth"
            )
        }
    }

    func logout(using client: DDPAIClient) async {
        stopHeartbeat()
        await client.logoutSession()
        client.sessionCookie = nil
        client.sessionIDValue = nil
        resolvedCookiePair = nil
        sessionId = nil
        state = .idle
        AppLogStore.record("Session fermée", category: "Auth")
    }

    func stopHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
    }

    private func startHeartbeatLoop(using client: DDPAIClient) {
        stopHeartbeat()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard !Task.isCancelled, let self else { break }
                await client.sendHeartbeat()
                self.lastHeartbeatAt = Date()
            }
        }
    }

    nonisolated static func extractErrcode(from rawBody: String) -> Int? {
        guard let data = rawBody.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] else {
            return nil
        }
        if let errcode = obj["errcode"] as? Int {
            return errcode
        }
        if let errStr = obj["errcode"] as? String, let code = Int(errStr) {
            return code
        }
        if let ret = obj["ret"] as? Int {
            return ret
        }
        return nil
    }

    nonisolated static func describeErrcode(_ code: Int) -> String {
        switch code {
        case 0:
            return "Authentifié"
        case 0x7700003a:
            return "Format JSON invalide (0x7700003a)"
        case 0x7700003c:
            return "Commande CGI introuvable (0x7700003c)"
        case 0x7700003d:
            return "Session expirée ou introuvable (0x7700003d)"
        case 0x7700003e:
            return "Identifiant ou mot de passe refusé (0x7700003e)"
        case 0x7700004f:
            return "Table de sessions pleine (0x7700004f)"
        case 0x77000050:
            return "Nombre max d'utilisateurs atteint (0x77000050)"
        default:
            return "Code erreur \(code) (0x\(String(code, radix: 16)))"
        }
    }

    // MARK: - Keychain Helpers

    private static func saveKeychainString(_ value: String, account: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]

        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess {
            let attributes: [String: Any] = [kSecValueData as String: data]
            SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        } else {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    private static func readKeychainString(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func deleteKeychainItem(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
