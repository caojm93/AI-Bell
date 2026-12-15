import Foundation

struct HTTPRequest: Sendable {
    enum Method: String, Sendable {
        case get = "GET"
        case post = "POST"
    }

    let method: Method
    let url: URL
    var headers: [String: String] = [:]
    var body: Data?
    var followsRedirects: Bool = true
    /// Whether transient transport errors (for example a dropped proxy tunnel)
    /// and gateway 502/503/504 responses may be retried on a fresh connection.
    /// Set to `false` for state-mutating requests such as OAuth token rotation.
    var allowsTransientRetry: Bool = true
}

struct HTTPResponse: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data

    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

protocol HTTPClient: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

actor URLSessionHTTPClient: HTTPClient {
    typealias Transport = @Sendable (URLRequest, URLSession) async throws -> (Data, URLResponse)

    static let defaultRetryDelays: [Duration] = [
        .milliseconds(1_200),
        .milliseconds(2_500)
    ]

    private static let retryableStatusCodes: Set<Int> = [502, 503, 504]
    private static let retryableURLErrorCodes: Set<URLError.Code> = [
        .timedOut,
        .cannotFindHost,
        .cannotConnectToHost,
        .networkConnectionLost,
        .dnsLookupFailed,
        .notConnectedToInternet,
        .secureConnectionFailed,
        .cannotLoadFromNetwork,
        .resourceUnavailable
    ]

    private var session: URLSession
    private var noRedirectSession: URLSession
    private let retryDelays: [Duration]
    private let transport: Transport

    init(
        retryDelays: [Duration] = URLSessionHTTPClient.defaultRetryDelays,
        transport: @escaping Transport = { request, session in
            try await session.data(for: request)
        }
    ) {
        session = Self.makeSession(followsRedirects: true)
        noRedirectSession = Self.makeSession(followsRedirects: false)
        self.retryDelays = retryDelays
        self.transport = transport
    }

    deinit {
        session.finishTasksAndInvalidate()
        noRedirectSession.finishTasksAndInvalidate()
    }

    private static func makeSession(followsRedirects: Bool) -> URLSession {
        let configuration = makeConfiguration()
        if followsRedirects {
            return URLSession(configuration: configuration)
        }
        return URLSession(
            configuration: configuration,
            delegate: NoRedirectSessionDelegate(),
            delegateQueue: nil
        )
    }

    private static func makeConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        return configuration
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        urlRequest.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }

        let maxRetries = request.allowsTransientRetry ? retryDelays.count : 0
        var attempt = 0

        while true {
            let targetSession = request.followsRedirects ? session : noRedirectSession
            do {
                let (data, response) = try await transport(urlRequest, targetSession)
                guard let httpResponse = response as? HTTPURLResponse else {
                    throw ProviderFailure(.transient, "The server returned an invalid response.")
                }

                var headers: [String: String] = [:]
                for (name, value) in httpResponse.allHeaderFields {
                    if let name = name as? String {
                        headers[name] = String(describing: value)
                    }
                }
                let result = HTTPResponse(
                    statusCode: httpResponse.statusCode,
                    headers: headers,
                    body: data
                )
                if attempt < maxRetries, Self.isRetryableStatusCode(result.statusCode) {
                    resetSession(followsRedirects: request.followsRedirects, matching: targetSession)
                    try await Task.sleep(for: retryDelays[attempt])
                    attempt += 1
                    continue
                }
                return result
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Self.isRetryableTransportError(error) {
                    // Always retire a session whose pooled proxy/TCP tunnel just broke
                    // so the retry (or next refresh) establishes a fresh connection.
                    resetSession(followsRedirects: request.followsRedirects, matching: targetSession)
                    if attempt < maxRetries {
                        try await Task.sleep(for: retryDelays[attempt])
                        attempt += 1
                        continue
                    }
                }
                throw error
            }
        }
    }

    static func isRetryableStatusCode(_ statusCode: Int) -> Bool {
        retryableStatusCodes.contains(statusCode)
    }

    static func isRetryableTransportError(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            return retryableURLErrorCodes.contains(urlError.code)
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return retryableURLErrorCodes.contains(URLError.Code(rawValue: nsError.code))
        }
        return false
    }

    private func resetSession(followsRedirects: Bool, matching failedSession: URLSession) {
        if followsRedirects {
            guard session === failedSession else { return }
            session.finishTasksAndInvalidate()
            session = Self.makeSession(followsRedirects: true)
        } else {
            guard noRedirectSession === failedSession else { return }
            noRedirectSession.finishTasksAndInvalidate()
            noRedirectSession = Self.makeSession(followsRedirects: false)
        }
    }
}
