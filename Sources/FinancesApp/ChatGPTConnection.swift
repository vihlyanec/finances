import Combine
import Foundation
import Security

@MainActor
final class ChatGPTConnection: ObservableObject {
    static let shared = ChatGPTConnection()

    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isDisconnecting = false
    @Published private(set) var hasSavedAccount = false
    @Published private(set) var accountEmail: String?

    private var registration: Registration?
    private var refreshTask: Task<String, Error>?
    private var requiresRefresh = false

    init() {
        registration = try? ChatGPTKeychain.read()
        isConnected = registration?.credentials != nil
        hasSavedAccount = registration != nil
        accountEmail = isConnected ? registration?.identity?.email : nil
    }

    func connect(useDifferentAccount: Bool = false) async throws {
        guard !isConnecting, !isDisconnecting, !isConnected else { return }
        isConnecting = true
        defer { isConnecting = false }

        let stored = try ChatGPTKeychain.read()
        let saved = useDifferentAccount ? nil : stored
        let oauth = ChatGPTOAuth()
        do {
            let authorization = try await oauth.authorize(
                clientID: saved?.clientID,
                hostID: Self.hostID,
                idTokenHint: saved?.credentials?.idToken,
                needsConsent: saved?.needsConsent == true
            )

            if stored == nil {
                // Keep a first registration available if its single-use code expires during exchange.
                try save(Registration(clientID: authorization.clientID))
            }

            let token = try await oauth.exchange(authorization)
            guard let idToken = token.idToken else { throw ChatGPTConnectionError.invalidIdentity }
            let identity = try await oauth.validateIdentity(idToken, authorization: authorization)
            if let previous = saved?.identity, previous.subject != identity.subject {
                throw ChatGPTConnectionError.invalidIdentity
            }
            var connected = Registration(clientID: authorization.clientID, identity: identity)
            do {
                connected.credentials = try Credentials(token: token, idToken: idToken)
            } catch ChatGPTConnectionError.permissionRequired {
                connected.needsConsent = true
                if !useDifferentAccount || stored == nil { try save(connected) }
                throw ChatGPTConnectionError.permissionRequired
            }
            try Task.checkCancellation()
            try save(connected)
            requiresRefresh = false
            accountEmail = identity.email
            isConnected = true
        } catch ChatGPTConnectionError.authorizationDenied {
            if var saved {
                saved.needsConsent = true
                try save(saved)
            }
            throw ChatGPTConnectionError.authorizationDenied
        } catch ChatGPTConnectionError.staleRegistration {
            if saved != nil || stored == nil { try resetRegistration() }
            throw ChatGPTConnectionError.staleRegistration
        }
    }

    func disconnect() async throws {
        guard !isConnecting, !isDisconnecting, isConnected else { return }
        isDisconnecting = true
        isConnected = false
        accountEmail = nil
        defer { isDisconnecting = false }

        // Wait for any rotating refresh so the newest refresh token is revoked.
        if let refreshTask { _ = try? await refreshTask.value }
        guard var saved = registration, let credentials = saved.credentials else { return }
        let revoked = await ChatGPTOAuth().revoke(refreshToken: credentials.refreshToken, clientID: saved.clientID)
        saved.credentials = nil
        registration = saved
        try clearCredentials(keeping: saved)
        if !revoked { throw ChatGPTConnectionError.revocationUnconfirmed }
    }

    func accessToken() async throws -> String {
        try Task.checkCancellation()
        guard isConnected, let saved = registration, let credentials = saved.credentials else {
            throw ChatGPTConnectionError.signInRequired
        }
        if !requiresRefresh && credentials.expiresAt.timeIntervalSinceNow > 60 {
            return credentials.accessToken
        }
        let refresh: Task<String, Error>
        if let refreshTask {
            refresh = refreshTask
        } else {
            refresh = Task { try await renew(saved, credentials: credentials) }
            refreshTask = refresh
        }
        let accessToken = try await refresh.value
        try Task.checkCancellation()
        guard isConnected else { throw ChatGPTConnectionError.signInRequired }
        return accessToken
    }

    func withAccessToken<Value>(
        retryIf shouldRetry: () -> Bool = { true }, _ operation: (String) async throws -> Value
    ) async throws -> Value {
        let token = try await accessToken()
        do {
            return try await operation(token)
        } catch let error as ChatGPTResponsesError where error.requiresFreshAccessToken && shouldRetry() {
            try Task.checkCancellation()
            if registration?.credentials?.accessToken == token { requiresRefresh = true }
            let freshToken = try await accessToken()
            return try await operation(freshToken)
        }
    }

    private func renew(_ saved: Registration, credentials: Credentials) async throws -> String {
        defer { refreshTask = nil }
        var updated = saved
        do {
            let token = try await ChatGPTOAuth().refresh(refreshToken: credentials.refreshToken, clientID: saved.clientID)
            updated.credentials = try Credentials(token: token, idToken: credentials.idToken, oldScopes: credentials.scopes)
            registration = updated
            try ChatGPTKeychain.write(updated)
            requiresRefresh = false
            return token.accessToken
        } catch ChatGPTConnectionError.staleRegistration {
            isConnected = false
            accountEmail = nil
            try resetRegistration()
            throw ChatGPTConnectionError.staleRegistration
        } catch let error as ChatGPTConnectionError where error == .signInRequired || error == .permissionRequired {
            updated.credentials = nil
            updated.needsConsent = error == .permissionRequired
            registration = updated
            isConnected = false
            accountEmail = nil
            try clearCredentials(keeping: updated)
            throw error
        }
    }

    private func save(_ registration: Registration) throws {
        try ChatGPTKeychain.write(registration)
        self.registration = registration
        hasSavedAccount = true
    }

    private func clearCredentials(keeping registration: Registration) throws {
        do {
            try save(registration)
        } catch {
            try resetRegistration()
        }
    }

    private func resetRegistration() throws {
        try ChatGPTKeychain.remove()
        registration = nil
        hasSavedAccount = false
    }

    private static var hostID: String {
        let key = "finances.signInWithChatGPT.hostID"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let host = "urn:uuid:\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(host, forKey: key)
        return host
    }
}

private struct Registration: Codable, Sendable {
    let clientID: String
    var identity: ChatGPTIdentity?
    var credentials: Credentials?
    var needsConsent: Bool? = nil
}

private struct Credentials: Codable, Sendable {
    let accessToken: String
    let refreshToken: String
    let idToken: String
    let expiresAt: Date
    let scopes: Set<String>

    init(token: ChatGPTOAuth.Token, idToken: String, oldScopes: Set<String>? = nil) throws {
        let scopes = token.scope.map { Set($0.split(whereSeparator: \.isWhitespace).map(String.init)) } ?? oldScopes ?? []
        guard scopes.contains("chatgpt.tokens.use.direct"), scopes.contains("resource.invoke") else {
            throw ChatGPTConnectionError.permissionRequired
        }
        guard token.tokenType.caseInsensitiveCompare("Bearer") == .orderedSame,
              !token.accessToken.isEmpty, let refreshToken = token.refreshToken,
              !refreshToken.isEmpty, token.expiresIn > 0 else {
            throw ChatGPTConnectionError.invalidResponse
        }
        self.scopes = scopes
        self.accessToken = token.accessToken
        self.refreshToken = refreshToken
        self.idToken = idToken
        self.expiresAt = Date().addingTimeInterval(token.expiresIn)
    }
}

private enum ChatGPTKeychain {
    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.vihlyanec.finances.chatgpt",
         kSecAttrAccount as String: "connection",
         kSecAttrSynchronizable as String: false]
    }

    static func read() throws -> Registration? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let registration = try? JSONDecoder().decode(Registration.self, from: data) else {
            throw ChatGPTConnectionError.keychainUnavailable
        }
        return registration
    }

    static func write(_ registration: Registration) throws {
        let data = try JSONEncoder().encode(registration)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(item as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = item
            attributes[kSecValueData as String] = data
            #if os(iOS)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #endif
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ChatGPTConnectionError.keychainUnavailable }
    }

    static func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ChatGPTConnectionError.keychainUnavailable
        }
    }
}
