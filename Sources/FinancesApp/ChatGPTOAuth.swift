#if os(macOS)
import AppKit
#elseif os(iOS)
import AuthenticationServices
import UIKit
#endif
import CryptoKit
import Foundation
import Network
import Security

enum ChatGPTConnectionError: LocalizedError, Equatable {
    case browserUnavailable, callbackUnavailable, timedOut, authorizationDenied, invalidResponse
    case invalidIdentity, permissionRequired, signInRequired, networkUnavailable
    case keychainUnavailable, revocationUnconfirmed, staleRegistration

    var errorDescription: String? {
        switch self {
        case .browserUnavailable: "Не удалось открыть браузер для входа в ChatGPT."
        case .callbackUnavailable: "Не удалось принять ответ от браузера. Попробуйте войти снова."
        case .timedOut: "Время для входа истекло. Попробуйте войти снова."
        case .authorizationDenied: "Вход в ChatGPT отменён или доступ отклонён."
        case .invalidResponse: "ChatGPT не смог завершить подключение. Попробуйте войти снова."
        case .invalidIdentity: "Не удалось подтвердить аккаунт ChatGPT."
        case .permissionRequired: "Разрешите приложению использовать ваш тариф ChatGPT при входе."
        case .signInRequired: "Войдите в ChatGPT, чтобы продолжить."
        case .networkUnavailable: "Не удалось связаться с ChatGPT. Проверьте подключение к интернету."
        case .keychainUnavailable: "Не удалось открыть или обновить запись ChatGPT в связке ключей."
        case .revocationUnconfirmed: "Приложение вышло из аккаунта. Чтобы отозвать доступ на стороне ChatGPT, отключите приложение в настройках ChatGPT."
        case .staleRegistration: "Срок действия подключения истёк. Подключите аккаунт ChatGPT заново."
        }
    }
}

struct ChatGPTIdentity: Codable, Sendable {
    let subject: String
    let email: String?
}

struct ChatGPTOAuth {
    private static let issuer = "https://auth.openai.com"
    private static let resource = "https://api.openai.com/v1"
    private static let dynamicClient = "dynamic_agent_client"
    private static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration, delegate: DisableRedirects(), delegateQueue: nil)
    }()

    struct Authorization: Sendable {
        let code: String
        let clientID: String
        let redirect: String
        let verifier: String
        let nonce: String
    }

    struct Token: Decodable, Sendable {
        let accessToken: String
        let refreshToken: String?
        let idToken: String?
        let tokenType: String
        let expiresIn: TimeInterval
        let scope: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token", refreshToken = "refresh_token", idToken = "id_token"
            case tokenType = "token_type", expiresIn = "expires_in", scope
        }
    }

    @MainActor
    func authorize(clientID: String?, hostID: String, idTokenHint: String?, needsConsent: Bool) async throws -> Authorization {
        let state = try Self.randomValue()
        let nonce = try Self.randomValue()
        let verifier = try Self.randomValue()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let loopback = try ChatGPTLoopback(state: state)
        let callback = try await loopback.waitForCallback { redirect in
            var parameters = [
                "client_id": clientID ?? Self.dynamicClient,
                "ext_agent_host_id": hostID,
                "response_type": "code",
                "redirect_uri": redirect,
                "scope": Self.scopes,
                "resource": Self.resource,
                "state": state,
                "nonce": nonce,
                "code_challenge_method": "S256",
                "code_challenge": challenge,
            ]
            if clientID == nil { parameters["agent_name_hint"] = "Финансы" }
            if let idTokenHint { parameters["id_token_hint"] = idTokenHint }
            if needsConsent { parameters["prompt"] = "consent" }
            var url = URLComponents(string: Self.issuer + "/api/accounts/authorize")!
            url.percentEncodedQuery = Self.formEncode(parameters)
            guard let browserURL = url.url else { throw ChatGPTConnectionError.browserUnavailable }
            return browserURL
        }
        let issuedID = callback.clientID ?? clientID
        guard let issuedID, !issuedID.isEmpty, issuedID != Self.dynamicClient,
              clientID == nil || clientID == issuedID else { throw ChatGPTConnectionError.invalidResponse }
        return Authorization(code: callback.code, clientID: issuedID, redirect: callback.redirect,
                             verifier: verifier, nonce: nonce)
    }

    func exchange(_ authorization: Authorization) async throws -> Token {
        try await requestToken([
            "grant_type": "authorization_code",
            "client_id": authorization.clientID,
            "code": authorization.code,
            "code_verifier": authorization.verifier,
            "redirect_uri": authorization.redirect,
            "resource": Self.resource,
        ])
    }

    func refresh(refreshToken: String, clientID: String) async throws -> Token {
        try await requestToken([
            "grant_type": "refresh_token",
            "client_id": clientID,
            "refresh_token": refreshToken,
            "resource": Self.resource,
        ])
    }

    func revoke(refreshToken: String, clientID: String) async -> Bool {
        struct Discovery: Decodable {
            let issuer: String
            let revocation_endpoint: URL
        }
        // Keep token requests on the authenticated OpenAI origin advertised by OIDC discovery.
        let discoveryURL = URL(string: Self.issuer + "/.well-known/openid-configuration")!
        for attempt in 0..<2 {
            do {
                let (data, status) = try await request(URLRequest(url: discoveryURL))
                if status >= 500 { throw ChatGPTConnectionError.networkUnavailable }
                guard status == 200, let discovery = try? JSONDecoder().decode(Discovery.self, from: data),
                      discovery.issuer == Self.issuer, discovery.revocation_endpoint.scheme == "https",
                      discovery.revocation_endpoint.host == "auth.openai.com", discovery.revocation_endpoint.port == nil,
                      discovery.revocation_endpoint.user == nil, discovery.revocation_endpoint.password == nil else { return false }
                let (_, revokedStatus) = try await request(Self.post(discovery.revocation_endpoint, [
                    "token": refreshToken, "token_type_hint": "refresh_token", "client_id": clientID,
                ]))
                if revokedStatus < 500 { return revokedStatus == 200 }
            } catch is CancellationError {
                return false
            } catch {
                // Retry a transient connection failure once before completing local sign-out.
            }
            if attempt == 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return false }
            }
        }
        return false
    }

    func validateIdentity(_ idToken: String, authorization: Authorization) async throws -> ChatGPTIdentity {
        let decoder = JSONDecoder()
        let segments = idToken.split(separator: ".", omittingEmptySubsequences: false)
        guard idToken.utf8.count <= 65_536, segments.count == 3,
              let headerData = Data(base64URL: segments[0]),
              let claimsData = Data(base64URL: segments[1]),
              let signature = Data(base64URL: segments[2]),
              let header = try? decoder.decode(IDHeader.self, from: headerData),
              header.alg == "RS256", !header.kid.isEmpty, header.crit == nil else {
            throw ChatGPTConnectionError.invalidIdentity
        }

        let jwksURL = URL(string: Self.issuer + "/.well-known/jwks.json")!
        let (data, status) = try await request(URLRequest(url: jwksURL))
        guard status == 200, let jwks = try? decoder.decode(JWKS.self, from: data) else {
            throw ChatGPTConnectionError.invalidResponse
        }
        let matches = jwks.keys.filter { $0.kid == header.kid }
        let signingInput = Data("\(segments[0]).\(segments[1])".utf8)
        guard matches.count == 1, let key = matches.first?.publicKey,
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                    signingInput as CFData, signature as CFData, nil),
              let claims = try? decoder.decode(IDClaims.self, from: claimsData),
              claims.iss == Self.issuer, claims.audience.contains(authorization.clientID),
              claims.audience.count == 1 || claims.azp == authorization.clientID,
              claims.azp == nil || claims.azp == authorization.clientID,
              !claims.sub.isEmpty, claims.nonce == authorization.nonce else {
            throw ChatGPTConnectionError.invalidIdentity
        }

        let now = Date().timeIntervalSince1970
        guard claims.exp > now - 5, claims.iat <= now + 5, claims.exp > claims.iat,
              claims.nbf.map({ $0 <= now + 5 }) ?? true else { throw ChatGPTConnectionError.invalidIdentity }
        return ChatGPTIdentity(subject: claims.sub, email: claims.email)
    }

    private func requestToken(_ fields: [String: String]) async throws -> Token {
        struct OAuthError: Decodable { let error: String }
        let url = URL(string: Self.issuer + "/api/accounts/oauth/token")!
        let (data, status) = try await request(Self.post(url, fields))
        guard status == 200 else {
            let code = (try? JSONDecoder().decode(OAuthError.self, from: data))?.error
            if code == "invalid_client" { throw ChatGPTConnectionError.staleRegistration }
            let terminalCodes = ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
                                 "refresh_token_invalidated", "refresh_token_reused"]
            if let code, terminalCodes.contains(code) { throw ChatGPTConnectionError.signInRequired }
            if code == "insufficient_scope" || code == "access_denied" { throw ChatGPTConnectionError.permissionRequired }
            if status >= 500 { throw ChatGPTConnectionError.networkUnavailable }
            throw ChatGPTConnectionError.invalidResponse
        }
        guard let token = try? JSONDecoder().decode(Token.self, from: data) else {
            throw ChatGPTConnectionError.invalidResponse
        }
        return token
    }

    private func request(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await Self.session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw ChatGPTConnectionError.invalidResponse }
            return (data, response.statusCode)
        } catch is URLError {
            try Task.checkCancellation()
            throw ChatGPTConnectionError.networkUnavailable
        }
    }

    private static func post(_ url: URL, _ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(formEncode(fields).utf8)
        return request
    }

    private static func randomValue() throws -> String {
        var buffer = Data(count: 32)
        let status = buffer.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, bytes.count, bytes.baseAddress!)
        }
        guard status == errSecSuccess else { throw ChatGPTConnectionError.invalidResponse }
        return buffer.base64URL
    }

    private static func formEncode(_ fields: [String: String]) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.sorted { $0.key < $1.key }.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")"
        }.joined(separator: "&")
    }
}

private final class DisableRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct IDHeader: Decodable {
    let alg: String
    let kid: String
    let crit: [String]?
}

private struct IDClaims: Decodable {
    let iss: String
    let sub: String
    let nonce: String
    let exp: TimeInterval
    let iat: TimeInterval
    let nbf: TimeInterval?
    let azp: String?
    let email: String?
    private let aud: Audience

    var audience: [String] { aud.values }

    private struct Audience: Decodable {
        let values: [String]

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(String.self) {
                values = [value]
            } else {
                values = try container.decode([String].self)
            }
        }
    }
}

private struct JWKS: Decodable {
    let keys: [Key]

    struct Key: Decodable {
        let kid: String?
        let kty: String
        let alg: String?
        let use: String?
        let key_ops: [String]?
        let n: String?
        let e: String?

        var publicKey: SecKey? {
            guard kty == "RSA", alg == nil || alg == "RS256", use == nil || use == "sig",
                  key_ops.map({ $0.contains("verify") }) ?? true,
                  let n, let e, let modulus = Data(base64URL: n[...]), let exponent = Data(base64URL: e[...]),
                  let first = modulus.first, first != 0, !exponent.isEmpty, modulus.count <= 1024, exponent.count <= 8 else { return nil }
            let keySize = modulus.count * 8 - first.leadingZeroBitCount
            guard keySize >= 2048 else { return nil }
            // SecKey imports a PKCS#1 sequence of the modulus and public exponent.
            let bytes = Self.der(0x30, Self.integer(modulus) + Self.integer(exponent))
            let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
            return SecKeyCreateWithData(bytes as CFData, attributes as CFDictionary, nil)
        }

        private static func integer(_ value: Data) -> Data {
            if let first = value.first, first & 0x80 != 0 { return der(0x02, Data([0]) + value) }
            return der(0x02, value)
        }

        private static func der(_ tag: UInt8, _ value: Data) -> Data {
            let count = value.count
            let length: [UInt8]
            switch count {
            case 0..<128: length = [UInt8(count)]
            case 128..<256: length = [0x81, UInt8(count)]
            default: length = [0x82, UInt8(count >> 8), UInt8(truncatingIfNeeded: count)]
            }
            return Data([tag] + length) + value
        }
    }
}

private extension Data {
    init?(base64URL value: Substring) {
        guard !value.isEmpty, value.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
    }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

@MainActor
private final class ChatGPTLoopback: NSObject {
    struct Callback: Sendable {
        let code: String
        let clientID: String?
        let redirect: String
    }

    private let listener: NWListener
    private let state: String
    private var redirect: String?
    private var completion: CheckedContinuation<Callback, Error>?
    private var timeout: Task<Void, Never>?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    #if os(iOS)
    private var webSession: ASWebAuthenticationSession?
    private var presentationContext: ChatGPTAuthenticationPresentation?
    #endif

    init(state: String) throws {
        self.state = state
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        do { listener = try NWListener(using: parameters) }
        catch { throw ChatGPTConnectionError.callbackUnavailable }
    }

    func waitForCallback(authorizationURL: @escaping @MainActor @Sendable (String) throws -> URL) async throws -> Callback {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                completion = continuation
                listener.stateUpdateHandler = { [weak self] status in
                    Task { @MainActor in self?.listenerChanged(status, authorizationURL: authorizationURL) }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    Task { @MainActor in
                        if let self { self.accept(connection) } else { connection.cancel() }
                    }
                }
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(300)) } catch { return }
                    self?.finish(.failure(ChatGPTConnectionError.timedOut))
                }
                listener.start(queue: .main)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func listenerChanged(_ status: NWListener.State, authorizationURL: @MainActor (String) throws -> URL) {
        guard completion != nil else { return }
        switch status {
        case .ready:
            guard redirect == nil, let port = listener.port else { return }
            let uri = "http://127.0.0.1:\(port.rawValue)/auth/callback"
            redirect = uri
            do { try openBrowser(authorizationURL(uri)) }
            catch { finish(.failure(error)) }
        case .failed, .cancelled:
            finish(.failure(ChatGPTConnectionError.callbackUnavailable))
        default:
            break
        }
    }

    private func openBrowser(_ url: URL) throws {
        #if os(macOS)
        guard NSWorkspace.shared.open(url) else { throw ChatGPTConnectionError.browserUnavailable }
        #elseif os(iOS)
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive && $0.keyWindow != nil })?.keyWindow else {
            throw ChatGPTConnectionError.browserUnavailable
        }
        let context = ChatGPTAuthenticationPresentation(window: window)
        // The authorization provider returns to the loopback listener. The system browser
        // remains above the app until the authenticated listener response closes the session.
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, error in
            let canceled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            Task { @MainActor in
                self?.finish(.failure(canceled ? ChatGPTConnectionError.authorizationDenied
                                     : ChatGPTConnectionError.browserUnavailable))
            }
        }
        session.presentationContextProvider = context
        presentationContext = context
        webSession = session
        guard session.start() else { throw ChatGPTConnectionError.browserUnavailable }
        #endif
    }

    private func accept(_ connection: NWConnection) {
        guard completion != nil, connections.count < 8 else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.start(queue: .main)
        receive(connection, previousData: Data())
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.connections.removeValue(forKey: id)?.cancel()
        }
    }

    private func receive(_ connection: NWConnection, previousData: Data) {
        let id = ObjectIdentifier(connection)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, self.connections[id] != nil else { return }
                let bytes = previousData + (data ?? Data())
                if let end = bytes.range(of: Data("\r\n\r\n".utf8))?.lowerBound, end <= 16_384 {
                    self.handle(connection, request: String(decoding: bytes.prefix(end), as: UTF8.self))
                } else if isComplete || error != nil || bytes.count > 16_384 {
                    self.connections.removeValue(forKey: id)?.cancel()
                } else {
                    self.receive(connection, previousData: bytes)
                }
            }
        }
    }

    private func handle(_ connection: NWConnection, request: String) {
        connections.removeValue(forKey: ObjectIdentifier(connection))
        let lines = request.components(separatedBy: "\r\n")
        let startLine = lines.first?.split(separator: " ") ?? []
        guard let redirect, let port = listener.port, startLine.count == 3, startLine[0] == "GET",
              startLine[2] == "HTTP/1.1", startLine[1].hasPrefix("/auth/callback?"),
              lines.dropFirst().filter({ $0.lowercased().hasPrefix("host:") }).map({
                  $0.dropFirst(5).trimmingCharacters(in: .whitespaces)
              }) == ["127.0.0.1:\(port.rawValue)"],
              let url = URLComponents(string: String(startLine[1])), url.percentEncodedPath == "/auth/callback",
              url.fragment == nil, let query = url.queryItems else {
            send(connection, code: 400, text: "Некорректный адрес для входа.")
            return
        }

        let items = Dictionary(grouping: query, by: \.name)
        guard items.values.allSatisfy({ $0.count == 1 }), items["state"]?.first?.value == state else {
            send(connection, code: 400, text: "Этот ответ не соответствует текущей попытке входа.")
            return
        }
        if let code = items["error"]?.first?.value {
            send(connection, code: 200, text: "ChatGPT не подтвердил вход. Вернитесь в «Финансы».")
            let error: ChatGPTConnectionError = code == "invalid_client" ? .staleRegistration : .authorizationDenied
            finish(.failure(error))
            return
        }
        guard let authorizationCode = items["code"]?.first?.value, !authorizationCode.isEmpty else {
            send(connection, code: 400, text: "В ответе ChatGPT отсутствует код входа.")
            finish(.failure(ChatGPTConnectionError.invalidResponse))
            return
        }
        send(connection, code: 200, text: "Ответ ChatGPT получен. Вернитесь в «Финансы».")
        finish(.success(Callback(code: authorizationCode, clientID: items["client_id"]?.first?.value, redirect: redirect)))
    }

    private func send(_ connection: NWConnection, code: Int, text: String) {
        let reason = code == 200 ? "OK" : "Bad Request"
        let headers = ["HTTP/1.1 \(code) \(reason)", "Content-Type: text/plain; charset=utf-8",
                       "Content-Length: \(text.utf8.count)", "Connection: close", "Cache-Control: no-store",
                       "Referrer-Policy: no-referrer", "X-Content-Type-Options: nosniff", "", ""]
        let body = Data((headers.joined(separator: "\r\n") + text).utf8)
        connection.send(content: body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func finish(_ result: Result<Callback, Error>) {
        guard let completion else { return }
        self.completion = nil
        timeout?.cancel()
        #if os(iOS)
        webSession?.cancel()
        webSession = nil
        presentationContext = nil
        #endif
        listener.cancel()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        completion.resume(with: result)
    }
}

#if os(iOS)
@MainActor
private final class ChatGPTAuthenticationPresentation: NSObject, ASWebAuthenticationPresentationContextProviding {
    let window: UIWindow

    init(window: UIWindow) {
        self.window = window
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
    }
}
#endif
