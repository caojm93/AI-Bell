import AppKit
import CryptoKit
import Network

/// A short-lived, local-only authorization for a deployment operation.
@MainActor
final class CloudflareOAuth {
    private static let scopes = ["account-settings.read", "workers-scripts.admin", "d1.write"]
    private static let port: NWEndpoint.Port = 48432
    private static let redirect = "http://127.0.0.1:\(port.rawValue)/oauth/callback"

    private static var clientID: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "CloudflareOAuthClientID") as? String,
              !id.isEmpty, !id.contains("$(") else { return nil }
        return id
    }
    static var configured: Bool { clientID != nil }

    private enum Failure: LocalizedError {
        case configuration, listener, browser, timedOut, denied, exchange, scopes

        var errorDescription: String? {
            let zh = L10n.isChinese
            switch self {
            case .configuration: return zh ? "此版本尚未配置 Cloudflare 授权。" : "Cloudflare authorization is not configured in this build."
            case .listener: return zh ? "无法监听本机授权端口 48432，请检查端口占用。" : "Cannot listen on local port 48432. Check if it is in use."
            case .browser: return zh ? "无法打开浏览器。" : "Cannot open the browser."
            case .timedOut: return zh ? "Cloudflare 授权超时，请重试。" : "Cloudflare authorization timed out. Try again."
            case .denied: return zh ? "未获 Cloudflare 授权。" : "Cloudflare authorization was declined."
            case .exchange: return zh ? "Cloudflare 授权码兑换失败，请重新授权。" : "Could not exchange the Cloudflare authorization code. Authorize again."
            case .scopes: return zh ? "缺少管理 Workers、D1 或读取账户的权限。" : "Missing Workers, D1 or account read permission."
            }
        }
    }

    func login() async throws -> String {
        guard let clientID = Self.clientID else { throw Failure.configuration }
        let state = Self.random()
        let verifier = Self.random()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var url = URLComponents(string: "https://dash.cloudflare.com/oauth2/auth")!
        url.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let authorization = url.url else { throw Failure.configuration }
        let code = try await Callback().receiveCode(state: state, authorization: authorization)
        try Task.checkCancellation()

        var request = URLRequest(url: URL(string: "https://dash.cloudflare.com/oauth2/token")!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: verifier)
        ]
        request.httpBody = body.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        struct Grant: Decodable {
            let access_token: String
            let token_type: String
            let scope: String?
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let grant = try? JSONDecoder().decode(Grant.self, from: data),
              grant.token_type.lowercased() == "bearer", !grant.access_token.isEmpty else { throw Failure.exchange }
        if let scope = grant.scope, !Set(Self.scopes).isSubset(of: scope.components(separatedBy: " ")) {
            throw Failure.scopes
        }
        return grant.access_token
    }

    private static func random() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { base64URL(Data($0)) }
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    @MainActor
    private final class Callback {
        private var pending: CheckedContinuation<String, Error>?

        func receiveCode(state: String, authorization: URL) async throws -> String {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self] status in
                Task { @MainActor in
                    guard let self, self.pending != nil else { return }
                    switch status {
                    case .ready:
                        if !NSWorkspace.shared.open(authorization) { self.finish(.failure(Failure.browser)) }
                    case .failed, .waiting: self.finish(.failure(Failure.listener))
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    guard let self else { connection.cancel(); return }
                    connection.start(queue: .main)
                    self.read(connection, state: state, data: Data())
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
                }
            }
            let timeout = Task {
                try await Task.sleep(for: .seconds(300))
                finish(.failure(Failure.timedOut))
            }
            defer { timeout.cancel(); listener.cancel() }
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await withCheckedThrowingContinuation { continuation in
                    pending = continuation
                    listener.start(queue: .main)
                }
            } onCancel: {
                Task { @MainActor in self.finish(.failure(CancellationError())) }
            }
        }

        private func finish(_ result: Result<String, Error>) {
            pending?.resume(with: result)
            pending = nil
        }

        private func read(_ connection: NWConnection, state: String, data: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384 - data.count) { [weak self] chunk, _, _, _ in
                Task { @MainActor in
                    guard let self, self.pending != nil, let chunk, !chunk.isEmpty else { connection.cancel(); return }
                    let received = data + chunk
                    if received.range(of: Data("\r\n\r\n".utf8)) == nil {
                        guard received.count < 16384 else { connection.cancel(); return }
                        return self.read(connection, state: state, data: received)
                    }
                    let result = Self.parse(received, state: state)
                    let status = result == nil ? "400 Bad Request" : "200 OK"
                    let message = result == nil ? "Invalid callback." : "Return to AI Bell. You can close this window."
                    let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n\(message)"
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                    if let result { self.finish(result) }
                }
            }
        }

        // Ignore stray browser requests and invalid states without ending the user's session.
        private static func parse(_ data: Data, state: String) -> Result<String, Error>? {
            let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
            let parts = lines[0].split(separator: " ")
            guard parts.count == 3, parts[0] == "GET",
                  lines.contains(where: { $0.lowercased() == "host: 127.0.0.1:\(port.rawValue)" }),
                  let callback = URLComponents(string: String(parts[1])), callback.scheme == nil,
                  callback.host == nil, callback.path == "/oauth/callback",
                  let query = callback.queryItems,
                  query.filter({ $0.name == "state" }).map(\.value) == [state] else { return nil }
            if query.contains(where: { $0.name == "error" }) { return .failure(Failure.denied) }
            let codes = query.filter { $0.name == "code" }
            guard codes.count == 1, let code = codes.first?.value, !code.isEmpty else { return nil }
            return .success(code)
        }
    }
}
