import CommonCrypto
import Foundation
import LocalAuthentication
import Security

struct CloudSyncConnection: Codable, Equatable, Sendable {
    let origin: URL
    let id: String
    let name: String
    let role: CloudSyncRole
    let account: String

    var keychainAccount: String { "\(origin.absoluteString)|\(id)" }
}

enum CloudSyncError: LocalizedError {
    case invalidURL, keychain, invalidResponse, invalidLogin, accountExists, invalidUsername, weakPassword
    case status(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL: L10n.tr("Enter the HTTPS address of your sync service.")
        case .keychain: L10n.tr("Could not access the sync key in Keychain.")
        case .invalidResponse: L10n.tr("The sync service returned an unexpected response.")
        case .invalidLogin: L10n.tr("Check your account and password.")
        case .accountExists: L10n.tr("This account name is taken. Sign in if it is yours.")
        case .invalidUsername: L10n.tr("Use 3–32 letters, numbers, underscores, or hyphens for your account name.")
        case .weakPassword: L10n.tr("Use a password with at least 12 characters and at most 256 UTF-8 bytes.")
        case .status(429): L10n.tr("Too many sync requests. Try again shortly.")
        case .status: L10n.tr("The sync service could not complete the request.")
        }
    }
}

struct CloudSyncClient: Sendable {
    static let defaultServer = "https://usage.growhub.cn"

    var session = URLSession(configuration: Self.configuration, delegate: NoRedirects(), delegateQueue: nil)

    private static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        return configuration
    }

    static func origin(from input: String) throws -> URL {
        guard var parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.scheme?.lowercased() == "https" ||
                (parts.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { throw CloudSyncError.invalidURL }
        parts.path = ""
        guard let url = parts.url else { throw CloudSyncError.invalidURL }
        return url
    }

    func authorize(
        origin: URL, account: String, password: String, name: String,
        role: CloudSyncRole, installationID: String, registering: Bool, setup: String? = nil
    ) async throws -> (connection: CloudSyncConnection, token: String) {
        struct Credentials: Encodable {
            let account: String
            var verifier: String?
            var salt: String?
            var key: String?
            let name: String
            let role: CloudSyncRole
            let installationId: String
        }
        struct Account: Encodable { let account: String }
        struct Salt: Decodable { let salt: String }
        struct Authorization: Decodable {
            struct Device: Decodable {
                let id: String
                let name: String
                let role: CloudSyncRole
            }
            let account: String
            let device: Device
            let token: String
        }

        let account = account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var credentials = Credentials(account: account, name: name, role: role, installationId: installationID)
        if !registering && account.contains("@") {
            credentials.key = password
        } else {
            guard account.range(of: #"^[a-z0-9][a-z0-9_-]{2,31}$"#, options: .regularExpression) != nil else {
                throw registering ? CloudSyncError.invalidUsername : CloudSyncError.invalidLogin
            }
            if registering {
                guard password.count >= 12, password.utf8.count <= 256 else { throw CloudSyncError.weakPassword }
                credentials.salt = try Self.randomSalt()
            }
            let salt: String
            if let localSalt = credentials.salt {
                salt = localSalt
            } else {
                do {
                    let (data, _) = try await send(
                        origin, path: ["account", "salt"], method: "POST", body: try encode(Account(account: account))
                    )
                    salt = try decode(Salt.self, from: data).salt
                } catch CloudSyncError.status(401) {
                    throw CloudSyncError.invalidLogin
                }
            }
            credentials.verifier = try await Task.detached(priority: .userInitiated) {
                try Self.deriveVerifier(password: password, salt: salt)
            }.value
        }
        try Task.checkCancellation()

        let authorization: Authorization
        do {
            // A new workers.dev hostname can become reachable at different edges seconds apart.
            let body = try encode(credentials)
            var attempts = registering && setup != nil ? 8 : 1
            while true {
                do {
                    let (data, _) = try await send(
                        origin, path: ["device", registering ? "register" : "login"],
                        method: "POST", body: body, setup: registering ? setup : nil
                    )
                    authorization = try decode(Authorization.self, from: data)
                    break
                } catch CloudSyncError.status(404) where attempts > 1 {
                    attempts -= 1
                    try await Task.sleep(for: .seconds(3))
                }
            }
        } catch CloudSyncError.status(401) {
            throw CloudSyncError.invalidLogin
        } catch CloudSyncError.status(409) {
            throw CloudSyncError.accountExists
        }
        guard authorization.account == account, authorization.device.role == role,
              authorization.token.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil else {
            throw CloudSyncError.invalidResponse
        }
        let connection = CloudSyncConnection(
            origin: origin, id: authorization.device.id, name: authorization.device.name,
            role: authorization.device.role, account: authorization.account
        )
        return (connection, authorization.token)
    }

    private static func randomSalt() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = bytes.withUnsafeMutableBytes { buffer in
            guard let address = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, address)
        }
        guard status == errSecSuccess else { throw CloudSyncError.invalidResponse }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func deriveVerifier(password: String, salt: String) throws -> String {
        let encodedSalt = Array(salt.utf8)
        guard encodedSalt.count == 32, password.utf8.count <= 256 else { throw CloudSyncError.invalidResponse }
        var saltBytes: [UInt8] = []
        for index in stride(from: 0, to: encodedSalt.count, by: 2) {
            let pair = String(decoding: encodedSalt[index...index + 1], as: UTF8.self)
            guard let byte = UInt8(pair, radix: 16) else { throw CloudSyncError.invalidResponse }
            saltBytes.append(byte)
        }
        let passwordBytes = Array(password.utf8CString)
        var result = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes, passwordBytes.count - 1, saltBytes, saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &result, 32
        )
        guard status == kCCSuccess else { throw CloudSyncError.invalidResponse }
        return result.map { String(format: "%02x", $0) }.joined()
    }

    func report(
        _ samples: [CloudSyncSample], at timestamp: Date,
        connection: CloudSyncConnection, token: String
    ) async throws {
        struct Report: Encodable { let reportedAt: Date; let providers: [CloudSyncSample] }
        _ = try await send(
            connection.origin, path: ["snapshots"], method: "POST", token: token,
            body: try encode(Report(reportedAt: timestamp, providers: samples))
        )
    }

    func dashboard(
        connection: CloudSyncConnection, token: String, etag: String?
    ) async throws -> (CloudSyncDashboard?, String?) {
        let (data, response) = try await send(connection.origin, path: ["dashboard"], token: token, etag: etag)
        if response.statusCode == 304 { return (nil, etag) }
        return (try decode(CloudSyncDashboard.self, from: data), response.value(forHTTPHeaderField: "ETag"))
    }

    func changeRole(_ role: CloudSyncRole, connection: CloudSyncConnection, token: String) async throws {
        struct Input: Encodable { let role: CloudSyncRole }
        struct Result: Decodable { let id: String; let role: CloudSyncRole }
        let (data, _) = try await send(
            connection.origin, path: ["device", "role"], method: "POST", token: token,
            body: try encode(Input(role: role))
        )
        let result = try decode(Result.self, from: data)
        guard result.id == connection.id, result.role == role else { throw CloudSyncError.invalidResponse }
    }

    func signOut(connection: CloudSyncConnection, token: String, installationID: String) async throws {
        struct Input: Encodable { let installationId: String }
        _ = try await send(
            connection.origin, path: ["device", "sign-out"], method: "POST", token: token,
            body: try encode(Input(installationId: installationID))
        )
    }

    private func send(
        _ origin: URL,
        path: [String],
        method: String = "GET",
        token: String? = nil,
        etag: String? = nil,
        body: Data? = nil, setup: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        let endpoint = path.reduce(origin.appendingPathComponent("v1")) { $0.appendingPathComponent($1) }
        var request = URLRequest(url: endpoint)
        request.httpMethod = method
        request.httpBody = body
        if let setup { request.setValue(setup, forHTTPHeaderField: "X-AIBell-Setup") }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw CloudSyncError.invalidResponse }
        guard (200..<300).contains(response.statusCode) || (response.statusCode == 304 && etag != nil) else {
            throw CloudSyncError.status(response.statusCode)
        }
        return (data, response)
    }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Int64((date.timeIntervalSince1970 * 1_000).rounded()))
        }
        return try encoder.encode(value)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw CloudSyncError.invalidResponse
        }
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum CloudSyncKeychain {
    static let tokenStorePath =
        "~/Library/Application Support/AI Bell/cloud-sync-tokens.json"

    private static let fileLock = NSLock()

    private static func query(_ connection: CloudSyncConnection) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "cn.growhub.aibell.cloud-sync",
            kSecAttrAccount as String: connection.keychainAccount,
        ]
    }

    static func read(
        _ connection: CloudSyncConnection,
        files: TextFileAccessing = LocalTextFileAccessor(),
        readLegacyKeychain: ((CloudSyncConnection) -> String?)? = nil,
        deleteLegacyKeychain: ((CloudSyncConnection) -> Void)? = nil
    ) throws -> String {
        if let stored = readFileToken(for: connection, files: files) {
            return stored
        }

        // One-time migration from legacy macOS Keychain storage so future
        // app rebuilds never trigger Keychain authorization prompts for sync.
        let legacyToken = readLegacyKeychain?(connection) ?? readFromLegacyKeychain(connection)
        guard let legacyToken, !legacyToken.isEmpty else {
            throw CloudSyncError.keychain
        }
        try? saveFileToken(legacyToken, for: connection, files: files)
        if let deleteLegacyKeychain {
            deleteLegacyKeychain(connection)
        } else {
            removeFromLegacyKeychain(connection)
        }
        return legacyToken
    }

    static func save(
        _ token: String,
        connection: CloudSyncConnection,
        files: TextFileAccessing = LocalTextFileAccessor(),
        deleteLegacyKeychain: ((CloudSyncConnection) -> Void)? = nil
    ) throws {
        do {
            try saveFileToken(token, for: connection, files: files)
        } catch {
            throw CloudSyncError.keychain
        }
        if let deleteLegacyKeychain {
            deleteLegacyKeychain(connection)
        } else {
            removeFromLegacyKeychain(connection)
        }
    }

    static func remove(
        _ connection: CloudSyncConnection,
        files: TextFileAccessing = LocalTextFileAccessor(),
        deleteLegacyKeychain: ((CloudSyncConnection) -> Void)? = nil
    ) throws {
        do {
            try removeFileToken(for: connection, files: files)
        } catch {
            throw CloudSyncError.keychain
        }
        if let deleteLegacyKeychain {
            deleteLegacyKeychain(connection)
        } else {
            removeFromLegacyKeychain(connection)
        }
    }

    private static func readFileToken(
        for connection: CloudSyncConnection,
        files: TextFileAccessing
    ) -> String? {
        fileLock.withLock {
            let tokens = loadFileMap(files: files)
            guard let token = tokens[connection.keychainAccount]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !token.isEmpty else {
                return nil
            }
            return token
        }
    }

    private static func saveFileToken(
        _ token: String,
        for connection: CloudSyncConnection,
        files: TextFileAccessing
    ) throws {
        try fileLock.withLock {
            var tokens = loadFileMap(files: files)
            tokens[connection.keychainAccount] = token
            let data = try JSONEncoder().encode(tokens)
            try files.writeText(tokenStorePath, String(decoding: data, as: UTF8.self))
        }
    }

    private static func removeFileToken(
        for connection: CloudSyncConnection,
        files: TextFileAccessing
    ) throws {
        try fileLock.withLock {
            guard files.exists(tokenStorePath) else { return }
            var tokens = loadFileMap(files: files)
            guard tokens.removeValue(forKey: connection.keychainAccount) != nil else { return }
            let data = try JSONEncoder().encode(tokens)
            try files.writeText(tokenStorePath, String(decoding: data, as: UTF8.self))
        }
    }

    private static func loadFileMap(files: TextFileAccessing) -> [String: String] {
        guard files.exists(tokenStorePath),
              let text = try? files.readText(tokenStorePath),
              let data = text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func readFromLegacyKeychain(_ connection: CloudSyncConnection) -> String? {
        // Try non-interactive first so we never prompt unless macOS requires it.
        let silentContext = LAContext()
        silentContext.interactionNotAllowed = true
        var silentQuery = query(connection)
        silentQuery[kSecReturnData as String] = true
        silentQuery[kSecUseAuthenticationContext as String] = silentContext

        var result: CFTypeRef?
        let silentStatus = SecItemCopyMatching(silentQuery as CFDictionary, &result)
        if silentStatus == errSecSuccess,
           let data = result as? Data,
           let token = String(data: data, encoding: .utf8),
           !token.isEmpty {
            return token
        }
        if silentStatus == errSecItemNotFound {
            return nil
        }

        var interactiveQuery = query(connection)
        interactiveQuery[kSecReturnData as String] = true
        result = nil
        guard SecItemCopyMatching(interactiveQuery as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    private static func removeFromLegacyKeychain(_ connection: CloudSyncConnection) {
        _ = SecItemDelete(query(connection) as CFDictionary)
    }
}
