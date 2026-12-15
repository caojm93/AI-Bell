import Foundation

enum GeminiUsageOutcome: Equatable, Sendable {
    case success(ProviderSnapshot)
    case signedOut
    case noQuotaWindows
    case verificationRequired
    case rateLimited(retryAt: Date)
    /// `detail` is a short diagnostic such as `HTTP 400` or `GraphQL: …`.
    case invalidResponse(String)
    case unavailable
}

/// One persisted `UsagePageQuery` request shape of gemini.google.com.
struct GeminiUsageQuery: Equatable, Hashable, Sendable {
    let signature: String
    let variables: String
}

/// Remembers which query shape last worked and throttles live signature
/// discovery, so steady-state refreshes cost exactly one request.
final class GeminiQueryCache: @unchecked Sendable {
    private let lock = NSLock()
    private var preferred: GeminiUsageQuery?
    private var discovered: [GeminiUsageQuery] = []
    private var lastDiscoveryAt: Date?
    private let discoveryInterval: TimeInterval

    init(discoveryInterval: TimeInterval = 30 * 60) {
        self.discoveryInterval = discoveryInterval
    }

    func orderedQueries(known: [GeminiUsageQuery]) -> [GeminiUsageQuery] {
        lock.lock()
        defer { lock.unlock() }
        var ordered: [GeminiUsageQuery] = []
        for query in [preferred].compactMap({ $0 }) + discovered + known
        where !ordered.contains(query) {
            ordered.append(query)
        }
        return ordered
    }

    func remember(_ query: GeminiUsageQuery) {
        lock.lock()
        preferred = query
        lock.unlock()
    }

    func addDiscovered(_ queries: [GeminiUsageQuery]) {
        lock.lock()
        for query in queries where !discovered.contains(query) {
            discovered.append(query)
        }
        lock.unlock()
    }

    /// Returns `true` (and records the attempt) when discovery may run now.
    func beginDiscovery(now: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let last = lastDiscoveryAt, now.timeIntervalSince(last) < discoveryInterval {
            return false
        }
        lastDiscoveryAt = now
        return true
    }
}

struct GeminiUsageClient: Sendable {
    static let baseOrigin = "https://gemini.google.com"
    static let executeQueryPath =
        "/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery"
    static let accountPrefixes = ["", "/u/1", "/u/2", "/u/3"]

    /// Persisted `UsagePageQuery` signatures seen in the wild, newest-working first.
    static let querySignature = "2/dWbCvkVB0X16r9NPnxifeOAAqdCqMf0xeWvau9yPy7g="
    static let alternateSignatures = [
        "2/eV2urSc0npZclHCYNGf6nOVD14WHCs52VfsJoHiZgEs=",
        "2/oee4e7iJB+YlSRDtGuxpv36rfWVddgii370z2JvCuVM="
    ]

    static let queryVariables =
        #"{"g1Request":{"entrypoints":["GEMINI_USAGE_SETTINGS_UPGRADE_BANNER"]},"workspaceRequest":{"recommendationsForSurfaceRequests":[]}}"#
    static let extendedQueryVariables =
        #"{"g1Request":{"entrypoints":["GEMINI_USAGE_SETTINGS_UPGRADE_BANNER","GEMINI_USAGE_SETTINGS_AI_CREDITS_UPSELL_CARD","GEMINI_USAGE_SETTINGS_UPGRADE_AND_CREDITS_BANNER"]},"workspaceRequest":{"recommendationsForSurfaceRequests":[{"recommendationSurface":{"rpOnramp":"GEMINI_CHAT_USAGE_LIMITS_UPSELL","version":"1"},"maxRecommendationCount":1}]}}"#
    static let surfaceQueryVariables =
        #"{"g1Request":{"entrypoints":["GEMINI_USAGE_SETTINGS_UPGRADE_BANNER","GEMINI_USAGE_SETTINGS_AI_CREDITS_UPSELL_CARD","GEMINI_USAGE_SETTINGS_UPGRADE_AND_CREDITS_BANNER"]},"workspaceRequest":{"surface":"GEMINI_CHAT_USAGE_LIMITS_UPSELL"}}"#

    static let knownQueries: [GeminiUsageQuery] = [
        GeminiUsageQuery(signature: querySignature, variables: queryVariables),
        GeminiUsageQuery(signature: querySignature, variables: extendedQueryVariables),
        GeminiUsageQuery(signature: alternateSignatures[0], variables: surfaceQueryVariables),
        GeminiUsageQuery(signature: alternateSignatures[1], variables: queryVariables)
    ]

    static let variableShapes = [queryVariables, extendedQueryVariables, surfaceQueryVariables]

    static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36"

    let http: HTTPClient
    let cache: GeminiQueryCache

    init(
        http: HTTPClient = URLSessionHTTPClient(),
        cache: GeminiQueryCache = GeminiQueryCache()
    ) {
        self.http = http
        self.cache = cache
    }

    static func queryURL(
        prefix: String = "",
        query: GeminiUsageQuery = knownQueries[0]
    ) -> URL? {
        let encodedSignature = encodeQueryComponent(query.signature)
        let encodedVariables = encodeQueryComponent(query.variables)
        let raw =
            "\(baseOrigin)\(prefix)\(executeQueryPath)" +
            "?query_signature=\(encodedSignature)&variables=\(encodedVariables)"
        return URL(string: raw)
    }

    static func requestHeaders(cookieHeader: String, prefix: String) -> [String: String] {
        var headers = [
            "Accept": "application/json",
            "Accept-Language": "en-US,en;q=0.9",
            "Cookie": cookieHeader,
            "Origin": baseOrigin,
            "Referer": "\(baseOrigin)\(prefix)/usage",
            "Sec-Fetch-Dest": "empty",
            "Sec-Fetch-Mode": "cors",
            "Sec-Fetch-Site": "same-origin",
            "User-Agent": userAgent,
            "X-Same-Domain": "1"
        ]
        if prefix.hasPrefix("/u/") {
            headers["X-Goog-AuthUser"] = String(prefix.dropFirst(3))
        }
        return headers
    }

    func fetchUsage(cookieHeader: String, now: Date) async -> GeminiUsageOutcome {
        var session = cookieHeader
        return await fetchUsage(updating: &session, now: now)
    }

    // Keep rotation local to one request chain. The shared HTTP client deliberately
    // has no cookie jar, so different accounts and providers cannot share cookies.
    func fetchUsage(updating cookieHeader: inout String, now: Date) async -> GeminiUsageOutcome {
        var tried: Set<GeminiUsageQuery> = []
        var firstDetail: String?

        for query in cache.orderedQueries(known: Self.knownQueries) {
            tried.insert(query)
            let outcome = await fetchAcrossAccounts(
                cookieHeader: &cookieHeader,
                query: query,
                now: now
            )
            if case .invalidResponse(let detail) = outcome {
                if firstDetail == nil { firstDetail = detail }
                continue
            }
            if case .success = outcome {
                cache.remember(query)
            }
            return outcome
        }

        // Every known shape was rejected: Google probably rotated the
        // persisted query. Look the live signature up (at most every 30 min).
        if cache.beginDiscovery(now: now) {
            let signatures = await discoverSignatures(cookieHeader: cookieHeader)
            let fresh = signatures.flatMap { signature in
                Self.variableShapes.map {
                    GeminiUsageQuery(signature: signature, variables: $0)
                }
            }.filter { !tried.contains($0) }

            for query in fresh.prefix(9) {
                let outcome = await fetchAcrossAccounts(
                    cookieHeader: &cookieHeader,
                    query: query,
                    now: now
                )
                if case .invalidResponse = outcome { continue }
                if case .success = outcome {
                    cache.addDiscovered([query])
                    cache.remember(query)
                }
                return outcome
            }
        }

        return .invalidResponse(firstDetail ?? "no usage data")
    }

    private func fetchAcrossAccounts(
        cookieHeader: inout String,
        query: GeminiUsageQuery,
        now: Date
    ) async -> GeminiUsageOutcome {
        for prefix in Self.accountPrefixes {
            guard var currentURL = Self.queryURL(prefix: prefix, query: query) else {
                return .invalidResponse("bad URL")
            }

            var redirectCount = 0
            followLoop: while true {
                guard let response = try? await http.send(HTTPRequest(
                    method: .get,
                    url: currentURL,
                    headers: Self.requestHeaders(
                        cookieHeader: GeminiCookieNormalizer.sanitizedRequestHeader(cookieHeader), prefix: prefix
                    ),
                    followsRedirects: false
                )) else {
                    return .unavailable
                }

                if [301, 302, 303, 307, 308].contains(response.statusCode) {
                    let location = response.header("Location") ?? ""
                    if Self.isGoogleSorryRedirect(location) {
                        return .verificationRequired
                    }
                    if Self.isSignInRedirect(location) {
                        return .signedOut
                    }
                    if redirectCount < 2,
                       let sameOriginTarget = Self.sameOriginQueryRedirect(
                           from: currentURL,
                           location: location
                       ) {
                        redirectCount += 1
                        currentURL = sameOriginTarget
                        continue followLoop
                    }
                    return .unavailable
                }

                switch response.statusCode {
                case 200:
                    switch GeminiUsageMapper.parse(response.body, now: now) {
                    case .snapshot(let snapshot):
                        cookieHeader = Self.rotatedSession(cookieHeader, response: response, url: currentURL, now: now)
                        return .success(snapshot)
                    case .tryNextAccount:
                        break followLoop
                    case .signedOut:
                        return .signedOut
                    case .noQuotaWindows:
                        return .noQuotaWindows
                    case .invalidResponse(let detail):
                        return .invalidResponse(detail)
                    }
                case 401, 403:
                    return .signedOut
                case 429:
                    return .rateLimited(
                        retryAt: ProviderParsing.retryDate(from: response, now: now)
                    )
                case 408, 500...:
                    return .unavailable
                default:
                    return .invalidResponse("HTTP \(response.statusCode)")
                }
            }
        }

        return .signedOut
    }

    // MARK: - Session maintenance and signature discovery

    private func usagePage(cookieHeader: String) async -> HTTPResponse? {
        guard let pageURL = URL(string: "\(Self.baseOrigin)/usage") else { return nil }
        return try? await http.send(HTTPRequest(
            method: .get, url: pageURL,
            headers: [
                "Accept": "text/html,application/xhtml+xml",
                "Accept-Language": "en-US,en;q=0.9",
                "Cookie": GeminiCookieNormalizer.sanitizedRequestHeader(cookieHeader),
                "User-Agent": Self.userAgent
            ],
            followsRedirects: false, allowsTransientRetry: false
        ))
    }

    func recoverSession(updating header: inout String, now: Date) async -> GeminiUsageOutcome {
        guard let page = await usagePage(cookieHeader: header) else { return .unavailable }
        if page.statusCode == 429 {
            return .rateLimited(retryAt: ProviderParsing.retryDate(from: page, now: now))
        }
        if Self.isGoogleSorryRedirect(page.header("Location") ?? "") { return .verificationRequired }
        guard page.statusCode == 200, let url = URL(string: "\(Self.baseOrigin)/usage") else {
            return .signedOut
        }
        let refreshed = Self.rotatedSession(header, response: page, url: url, now: now)
        guard refreshed != header, !Task.isCancelled else { return .signedOut }
        header = refreshed
        return await fetchUsage(updating: &header, now: now)
    }

    private static func rotatedSession(_ header: String, response: HTTPResponse, url: URL, now: Date) -> String {
        guard let field = response.header("Set-Cookie") else { return header }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": field], for: url)
        var pairs = header.components(separatedBy: "; ")
        var changed = false
        for cookie in cookies {
            guard GeminiCookieNormalizer.isMatchingGoogleDomain(cookie.domain), cookie.path == "/",
                  cookie.isSecure, GeminiCookieNormalizer.essentialCookieNames.contains(cookie.name),
                  !cookie.value.isEmpty, cookie.value != "deleted",
                  cookie.expiresDate.map({ $0 > now }) ?? true,
                  cookie.value.utf8.allSatisfy({ $0 > 32 && $0 < 127 && $0 != 59 }) else { continue }
            let prefix = cookie.name + "="
            let pair = prefix + cookie.value
            if let index = pairs.firstIndex(where: { $0.hasPrefix(prefix) }) {
                pairs[index] = pair
            } else {
                pairs.append(pair)
            }
            changed = true
        }
        return changed ? pairs.joined(separator: "; ") : header
    }

    private func discoverSignatures(cookieHeader: String) async -> [String] {
        guard let page = await usagePage(cookieHeader: cookieHeader),
              page.statusCode == 200,
              let html = String(data: page.body, encoding: .utf8) else { return [] }

        var found = Self.extractUsageSignatures(from: html)
        if found.isEmpty {
            // Script bundles are public static assets: never send the cookie there.
            for scriptURL in Self.bundleScriptURLs(in: html).prefix(12) {
                guard let script = try? await http.send(HTTPRequest(
                    method: .get,
                    url: scriptURL,
                    headers: [
                        "Accept": "*/*",
                        "Referer": "\(Self.baseOrigin)/",
                        "User-Agent": Self.userAgent
                    ]
                )),
                      script.statusCode == 200,
                      let text = String(data: script.body, encoding: .utf8) else {
                    continue
                }
                found = Self.extractUsageSignatures(from: text)
                if !found.isEmpty { break }
            }
        }
        return found
    }

    /// Finds persisted-query signatures (`2/<base64>=`) that sit near usage-page
    /// identifiers, so unrelated queries in the same bundle are ignored.
    static func extractUsageSignatures(from rawText: String) -> [String] {
        let text = rawText
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u002f", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: "\\u003d", with: "=", options: .caseInsensitive)
            .replacingOccurrences(of: "\\u002b", with: "+", options: .caseInsensitive)
        guard let regex = try? NSRegularExpression(
            pattern: #"2/[A-Za-z0-9+_\-]{40,46}={0,2}"#
        ) else {
            return []
        }
        let markers = ["UsagePage", "getUsageInfo", "GXU_", "GEMINI_USAGE_SETTINGS"]
        let nsText = text as NSString
        var results: [String] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let signature = nsText.substring(with: match.range)
            let start = max(0, match.range.location - 600)
            let end = min(nsText.length, match.range.location + match.range.length + 600)
            let window = nsText.substring(with: NSRange(location: start, length: end - start))
            guard markers.contains(where: { window.contains($0) }),
                  !results.contains(signature) else {
                continue
            }
            results.append(signature)
        }
        return results
    }

    static func bundleScriptURLs(in rawHTML: String) -> [URL] {
        let html = rawHTML
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u002f", with: "/", options: .caseInsensitive)
        guard let regex = try? NSRegularExpression(
            pattern: #"(?:https:)?//www\.gstatic\.com/_/mss/boq-bard-web/[^"'\s<>\\]+"#
        ) else {
            return []
        }
        let nsHTML = html as NSString
        var urls: [URL] = []
        for match in regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) {
            var raw = nsHTML.substring(with: match.range)
                .replacingOccurrences(of: "&amp;", with: "&")
            if raw.hasPrefix("//") {
                raw = "https:" + raw
            }
            guard let url = URL(string: raw),
                  url.host?.lowercased() == "www.gstatic.com",
                  !urls.contains(url),
                  !raw.contains("/css/"),
                  !raw.hasSuffix(".css") else {
                continue
            }
            urls.append(url)
        }
        return urls.sorted { lhs, rhs in
            let lPriority = lhs.absoluteString.localizedCaseInsensitiveContains("usage") ? 0 : 1
            let rPriority = rhs.absoluteString.localizedCaseInsensitiveContains("usage") ? 0 : 1
            return lPriority < rPriority
        }
    }

    // MARK: - Helpers

    private static func isGoogleSorryRedirect(_ location: String) -> Bool {
        location.range(
            of: #"^https:\/\/(?:www\.)?google\.com\/sorry(?:\/|[?#]|$)"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    private static func isSignInRedirect(_ location: String) -> Bool {
        location.range(
            of: #"^https:\/\/accounts\.google\.com(?:\/|$)"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil || location.localizedCaseInsensitiveContains("ServiceLogin")
    }

    private static func sameOriginQueryRedirect(
        from current: URL,
        location: String
    ) -> URL? {
        guard !location.isEmpty,
              let resolved = URL(string: location, relativeTo: current)?.absoluteURL,
              resolved.scheme?.lowercased() == "https",
              resolved.host?.lowercased() == "gemini.google.com",
              resolved.port == nil || resolved.port == 443,
              resolved.user == nil,
              resolved.password == nil,
              resolved.path.hasSuffix(executeQueryPath) else {
            return nil
        }
        return resolved
    }

    private static func encodeQueryComponent(_ value: String) -> String {
        let allowed = Set(
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8
        )
        return value.utf8.map { byte in
            allowed.contains(byte)
                ? String(UnicodeScalar(byte))
                : String(format: "%%%02X", byte)
        }.joined()
    }
}
