import CommonCrypto
import CryptoKit
import Foundation
import os
import XCTest
@testable import AIBell

private struct StubGeminiCookieExtractor: GeminiCookieExtracting {
    var items: [GeminiCookieCandidate] = []

    func candidates(interactive: Bool) -> [GeminiCookieCandidate] {
        items
    }
}

final class GeminiTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static let usageBody = #"""
    )]}'
    [{"data":{"viewer":{"rpcs":{"getUsageInfo":{"subscriptionTier":"TIER1","pools":[
      {"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.24,
       "gxu":{"windowRefreshesAt":"2027-01-15T05:43:53.558200Z"}},
      {"poolType":"GXU_WEEKLY","percentageUsed":0.08,
       "gxu":{"windowRefreshesAt":"2027-01-21T04:43:53.558273Z"}}
    ]}}}},"errors":[{"message":"Unrelated upsell unavailable"}]}]
    """#

    private static let permissionDeniedBody = #"""
    [{"data":{"viewer":{"rpcs":{"getUsageInfo":null}}},"errors":[
      {"message":"The caller does not have permission","path":["viewer","rpcs","getUsageInfo"],
       "extensions":{"status":{"code":7}}}
    ]}]
    """#

    func testMapperDecodesFiveHourAndWeeklyPoolsAndPlan() throws {
        let parsed = GeminiUsageMapper.parse(Data(Self.usageBody.utf8), now: now)
        guard case .snapshot(let snapshot) = parsed else {
            XCTFail("Expected snapshot, got \(parsed)")
            return
        }

        XCTAssertEqual(snapshot.provider, .gemini)
        XCTAssertEqual(snapshot.planName, "Google AI Pro")
        XCTAssertEqual(snapshot.windows.map(\.kind), [.session, .weekly])
        XCTAssertEqual(snapshot.windows[0].usedPercent, 24, accuracy: 0.001)
        XCTAssertEqual(snapshot.windows[1].usedPercent, 8, accuracy: 0.001)
        XCTAssertNotNil(snapshot.windows[0].resetsAt)
        XCTAssertNotNil(snapshot.windows[0].startsAt)
        XCTAssertNotNil(snapshot.windows[1].resetsAt)
    }

    func testMapperClassifiesSignedOutAccountPermissionAndEmptyPools() {
        XCTAssertEqual(
            GeminiUsageMapper.parse(Data(#"[{"data":{"viewer":null}}]"#.utf8), now: now),
            .signedOut
        )
        XCTAssertEqual(
            GeminiUsageMapper.parse(Data("<!DOCTYPE html><html></html>".utf8), now: now),
            .signedOut
        )
        XCTAssertEqual(
            GeminiUsageMapper.parse(Data(Self.permissionDeniedBody.utf8), now: now),
            .tryNextAccount
        )
        XCTAssertEqual(
            GeminiUsageMapper.parse(
                Data(#"[{"data":{"viewer":{"rpcs":{"getUsageInfo":{"pools":[]}}}}}]"#.utf8),
                now: now
            ),
            .noQuotaWindows
        )
        XCTAssertEqual(GeminiUsageMapper.planName(from: "TIER2"), "Google AI Ultra")
        XCTAssertEqual(GeminiUsageMapper.planName(from: "AI_PLUS"), "Google AI Plus")
        XCTAssertEqual(GeminiUsageMapper.planName(from: "FREE"), "Free")
        XCTAssertNil(GeminiUsageMapper.planName(from: "UNRECOGNIZED"))
    }

    func testClientTraversesSecondaryGoogleAccountIndexOnPermissionDenied() async {
        let http = MockHTTPClient([
            httpResponse(200, json: Self.permissionDeniedBody),
            httpResponse(200, json: Self.usageBody)
        ])
        let client = GeminiUsageClient(http: http)

        let outcome = await client.fetchUsage(
            cookieHeader: "__Secure-1PSID=abc",
            now: now
        )
        guard case .success(let snapshot) = outcome else {
            XCTFail("Expected success, got \(outcome)")
            return
        }
        XCTAssertEqual(snapshot.windows.first?.usedPercent, 24)

        let requests = await http.capturedRequests()
        XCTAssertEqual(requests.count, 2)
        XCTAssertFalse(requests[0].followsRedirects)
        XCTAssertTrue(requests[0].url.path.hasPrefix("/_/BardChatUi/"))
        XCTAssertTrue(requests[1].url.path.hasPrefix("/u/1/_/BardChatUi/"))
    }

    func testClientDistinguishesSorryVerificationFromSignInRedirect() async {
        let sorryHTTP = MockHTTPClient([
            httpResponse(302, headers: ["Location": "https://www.google.com/sorry/index?continue=x"])
        ])
        let sorryOutcome = await GeminiUsageClient(http: sorryHTTP).fetchUsage(
            cookieHeader: "__Secure-1PSID=abc",
            now: now
        )
        XCTAssertEqual(sorryOutcome, .verificationRequired)

        let loginHTTP = MockHTTPClient([
            httpResponse(302, headers: ["Location": "https://accounts.google.com/ServiceLogin"])
        ])
        let loginOutcome = await GeminiUsageClient(http: loginHTTP).fetchUsage(
            cookieHeader: "__Secure-1PSID=abc",
            now: now
        )
        XCTAssertEqual(loginOutcome, .signedOut)
    }

    func testProviderFallsBackFromExpiredSavedSessionToDiscoveredCookieAndPersistsIt() async throws {
        let files = MemoryFiles()
        let authStore = GeminiAuthStore(
            environment: MockEnvironment(),
            files: files,
            extractor: StubGeminiCookieExtractor(items: [
                GeminiCookieCandidate(
                    cookieHeader: "__Secure-1PSID=fresh_from_mac_app",
                    source: "Gemini.app"
                )
            ]),
            dateProvider: FixedDateProvider(value: now)
        )
        try authStore.saveSession(
            cookieHeader: "__Secure-1PSID=stale_cookie",
            source: "Chrome"
        )

        let http = MockHTTPClient([
            httpResponse(200, json: #"[{"data":{"viewer":null}}]"#),
            httpResponse(200, json: Self.usageBody)
        ])
        let provider = GeminiProvider(
            authStore: authStore,
            client: GeminiUsageClient(http: http),
            dateProvider: FixedDateProvider(value: now)
        )

        let snapshot = try await provider.fetch()
        XCTAssertEqual(snapshot.provider, .gemini)
        XCTAssertEqual(snapshot.planName, "Google AI Pro")
        XCTAssertEqual(
            authStore.loadSavedSession()?.cookieHeader,
            "__Secure-1PSID=fresh_from_mac_app"
        )
        XCTAssertEqual(authStore.loadSavedSession()?.source, "Gemini.app")
    }

    private func savedLogin() throws -> GeminiAuthStore {
        let store = GeminiAuthStore(environment: MockEnvironment(), files: MemoryFiles(),
                                    extractor: StubGeminiCookieExtractor(), dateProvider: FixedDateProvider(value: now))
        try store.saveSession(cookieHeader: "SID=existing; SIDCC=old", source: "Edge")
        return store
    }

    func testSessionUpdateIsUsedOnNextPollWithoutExtraRequests() async throws {
        let store = try savedLogin()
        let http = MockHTTPClient([
            httpResponse(200, json: Self.usageBody, headers: [
                "Set-Cookie": "SIDCC=fresh; Domain=.google.com; Path=/; Secure; HttpOnly, OTHER=ignored; Path=/; Secure"
            ]),
            httpResponse(200, json: Self.usageBody)
        ])
        let provider = GeminiProvider(authStore: store, client: GeminiUsageClient(http: http))
        _ = try await provider.fetch()
        _ = try await provider.fetch()
        let requests = await http.capturedRequests()
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.last?.headers["Cookie"], "SID=existing; SIDCC=fresh")
        XCTAssertEqual(store.loadSavedSession()?.source, "Edge")
    }

    func testSignedOutSessionRefreshesOnceAndValidatesBeforeSaving() async throws {
        let store = try savedLogin()
        let http = MockHTTPClient([
            httpResponse(401),
            httpResponse(200, headers: ["Set-Cookie": "SIDCC=renewed; Path=/; Secure"]),
            httpResponse(200, json: Self.usageBody)
        ])
        let provider = GeminiProvider(authStore: store, client: GeminiUsageClient(http: http))
        _ = try await provider.fetch()
        let requests = await http.capturedRequests()
        XCTAssertEqual(requests.map { $0.url.path }, [
            GeminiUsageClient.executeQueryPath, "/usage", GeminiUsageClient.executeQueryPath
        ])
        XCTAssertTrue(requests.allSatisfy { !$0.followsRedirects && $0.url.host == "gemini.google.com" })
        XCTAssertEqual(requests.last?.headers["Cookie"], "SID=existing; SIDCC=renewed")
        XCTAssertEqual(store.loadSavedSession()?.cookieHeader, "SID=existing; SIDCC=renewed")
    }

    func testUnverifiedRenewalDoesNotReplaceLoginOrLoop() async throws {
        let store = try savedLogin()
        let original = store.loadSavedSession()
        let http = MockHTTPClient([
            httpResponse(401),
            httpResponse(200, headers: ["Set-Cookie": "SIDCC=rejected; Path=/; Secure"]),
            httpResponse(401), httpResponse(401)
        ])
        let provider = GeminiProvider(authStore: store, client: GeminiUsageClient(http: http))
        for _ in 0..<2 {
            do { _ = try await provider.fetch(); XCTFail("Expected sign-in required") }
            catch let failure as ProviderFailure { XCTAssertEqual(failure.kind, .authentication) }
        }
        let requests = await http.capturedRequests()
        XCTAssertEqual(requests.filter { $0.url.path == "/usage" }.count, 1)
        XCTAssertEqual(store.loadSavedSession(), original)
    }

    func testBackgroundUpdateDoesNotOverwriteNewOrClearedSession() throws {
        let store = try savedLogin()
        let old = store.loadSavedSession()
        try store.saveManualCookie("SID=new")
        try store.saveIfUnchanged("SID=late", source: "Edge", replacing: old)
        XCTAssertEqual(store.loadSavedSession()?.cookieHeader, "SID=new")
        store.clearSavedSession()
        try store.saveIfUnchanged("SID=late", source: "Edge", replacing: old)
        XCTAssertNil(store.loadSavedSession())
    }

    func testIgnoresUnrelatedOrWrongScopeCookies() async throws {
        let store = try savedLogin()
        let original = store.loadSavedSession()
        for field in ["SID=bad; Domain=.example.com; Path=/; Secure",
                      "SID=bad; Path=/other; Secure", "SID=bad; Path=/",
                      "SID=bad; Path=/; Secure; Expires=Thu, 01 Jan 1970 00:00:00 GMT"] {
            let http = MockHTTPClient([httpResponse(200, json: Self.usageBody, headers: ["Set-Cookie": field])])
            _ = try await GeminiProvider(authStore: store, client: GeminiUsageClient(http: http)).fetch()
            XCTAssertEqual(store.loadSavedSession(), original)
        }
    }

    func testBackgroundDiscoverySkipsProtectedContainers() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }

        let paths = [
            "Library/HTTPStorages/com.google.GeminiMacOS/Cookies.binarycookies": "desktop",
            "Library/Containers/com.google.GeminiMacOS/Data/Library/Cookies/Cookies.binarycookies": "container",
            "Library/Containers/com.google.GeminiMacOS.WidgetExtension/Data/Cookies.binarycookies": "widget",
            "Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies": "safari"
        ]
        for (path, cookie) in paths {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.makeBinaryCookies(
                domain: ".google.com", name: "__Secure-1PSID", path: "/", value: cookie,
                expiresAt: now.addingTimeInterval(3_600)
            ).write(to: file)
        }

        let extractor = SystemGeminiCookieExtractor(
            dateProvider: FixedDateProvider(value: now), homeDirectory: home.path
        )
        XCTAssertEqual(extractor.candidates(interactive: false).map(\.cookieHeader), ["__Secure-1PSID=desktop"])
        XCTAssertEqual(Set(extractor.candidates(interactive: true).map(\.cookieHeader)), [
            "__Secure-1PSID=container", "__Secure-1PSID=desktop", "__Secure-1PSID=safari"
        ])
    }

    func testBackgroundDiscoverySkipsChromiumAndImportRespectsDenialAcrossProfiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        for relative in ["Google/Gemini/Cookies", "Google/Chrome/Default/Cookies",
                         "Google/Chrome/Profile 1/Network/Cookies", "Microsoft Edge/Default/Cookies"] {
            let file = home.appendingPathComponent("Library/Application Support/\(relative)")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }
        let runner = ScriptedProcessRunner(["/usr/bin/sqlite3": ProcessResult(
            exitCode: 0, stdout: "SID\t\t76313000\t.google.com\n", stderr: ""
        )])
        let lookups = OSAllocatedUnfairLock(initialState: [String]())
        let reader = GeminiSafeStorageKeyReader { service, _, _ in
            lookups.withLock { $0.append(service) }
            return .denied
        }
        let extractor = SystemGeminiCookieExtractor(runner: runner, safeStorage: reader, homeDirectory: home.path)
        XCTAssertTrue(extractor.candidates(interactive: false).isEmpty)
        XCTAssertTrue(runner.recordedCalls().isEmpty)
        XCTAssertNil(reader.passphrase(service: "Chrome Safe Storage", account: "Chrome", interactive: false))
        XCTAssertTrue(lookups.withLock { $0.isEmpty })

        XCTAssertTrue(extractor.candidates(interactive: true).isEmpty)
        XCTAssertEqual(lookups.withLock { $0 }, [
            "Gemini Safe Storage", "Google Gemini Safe Storage", "Chrome Safe Storage", "Microsoft Edge Safe Storage"
        ])
    }

    func testExplicitImportCanStillFindAnItemWithoutAnAccountFilter() {
        let reader = GeminiSafeStorageKeyReader { _, account, _ in
            account == nil ? .found("test") : .missing
        }
        XCTAssertNil(reader.passphrase(service: "test", account: "test", interactive: true))
        XCTAssertEqual(reader.passphrase(service: "test", account: nil, interactive: true), "test")
        XCTAssertNil(reader.passphrase(service: "test", account: nil, interactive: false))
    }

    func testCookieNormalizerAndBinaryCookiesParserAndChromiumV10Crypto() throws {
        XCTAssertEqual(
            GeminiCookieNormalizer.normalizeManualInput("Cookie: __Secure-1PSID=xyz; SID=123"),
            "__Secure-1PSID=xyz; SID=123"
        )
        XCTAssertEqual(
            GeminiCookieNormalizer.normalizeManualInput("raw_psid_token"),
            "__Secure-1PSID=raw_psid_token"
        )
        XCTAssertNil(GeminiCookieNormalizer.normalizeManualInput("PREF=hl=zh-CN"))

        // BinaryCookies fixture
        let binary = Self.makeBinaryCookies(
            domain: ".google.com",
            name: "__Secure-1PSID",
            path: "/",
            value: "binary_token_value",
            expiresAt: now.addingTimeInterval(3_600)
        )
        XCTAssertEqual(
            GeminiBinaryCookiesParser.extractGoogleCookieHeader(from: binary, now: now),
            "__Secure-1PSID=binary_token_value"
        )

        // Chromium v10 with 32-byte SHA256(host_key) domain-binding prefix (Chrome 130+)
        let passphrase = "test-safe-storage-pass"
        let hostKey = ".google.com"
        let key = try XCTUnwrap(GeminiChromiumCrypto.derivedKey(passphrase: passphrase))
        let digest = Data(SHA256.hash(data: Data(hostKey.utf8)))
        let plaintext = digest + Data("chromium_v24_cookie".utf8)
        let encrypted = try Self.encryptChromiumV10(plaintext: plaintext, key: key)

        XCTAssertEqual(
            GeminiChromiumCrypto.decryptCookieValue(
                encrypted: encrypted,
                passphrase: passphrase,
                hostKey: hostKey
            ),
            "chromium_v24_cookie"
        )
    }

    func testMapperMergesChunkedPayloadAndTreatsOmittedPercentageAsZero() {
        let chunked = #"""
        )]}'
        [
          {"data":{"viewer":{"rpcs":{"unrelatedUpsell":{}}}}},
          {"data":{"viewer":{"rpcs":{"getUsageInfo":{"subscriptionTier":"TIER1","pools":[
            {"poolType":"GXU_FIVE_HOURLY","gxu":{"windowRefreshesAt":"2027-01-15T05:43:53Z"}}
          ]}}}}}
        ]
        """#
        let parsed = GeminiUsageMapper.parse(Data(chunked.utf8), now: now)
        guard case .snapshot(let snapshot) = parsed else {
            XCTFail("Expected snapshot, got \(parsed)")
            return
        }
        XCTAssertEqual(snapshot.planName, "Google AI Pro")
        XCTAssertEqual(snapshot.windows.count, 1)
        XCTAssertEqual(snapshot.windows[0].kind, .session)
        XCTAssertEqual(snapshot.windows[0].usedPercent, 0, accuracy: 0.001)
    }

    func testClientFallsBackAcrossKnownSignaturesAndDiscoversLiveSignature() async {
        let html = #"""
        <script src="https://www.gstatic.com/_/mss/boq-bard-web/_/js/k=boq-bard-web.UsagePage/am=x/d=1"></script>
        """#
        let script = #"const UsagePageQuery = { signature: "2/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", field: "getUsageInfo" };"#
        let http = MockHTTPClient([
            httpResponse(400, json: #"{"error":"stale"}"#),
            httpResponse(400, json: #"{"error":"stale"}"#),
            httpResponse(400, json: #"{"error":"stale"}"#),
            httpResponse(400, json: #"{"error":"stale"}"#),
            httpResponse(200, json: html),
            httpResponse(200, json: script),
            httpResponse(200, json: Self.usageBody)
        ])
        let client = GeminiUsageClient(http: http)
        let outcome = await client.fetchUsage(
            cookieHeader: "__Secure-1PSID=abc",
            now: now
        )
        guard case .success(let snapshot) = outcome else {
            XCTFail("Expected success after live signature discovery, got \(outcome)")
            return
        }
        XCTAssertEqual(snapshot.windows.first?.usedPercent, 24)

        let requests = await http.capturedRequests()
        XCTAssertEqual(requests.count, 7)
        XCTAssertNil(requests[5].headers["Cookie"])
        XCTAssertTrue(
            requests[6].url.absoluteString.contains("query_signature=2%2FAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA%3D")
        )
    }

    func testCookieSanitizerCapsOversizedHeaderKeepingSessionCookiesFirst() {
        let bloat = (0..<60).map { "TRACK_\($0)=\(String(repeating: "x", count: 200))" }.joined(separator: "; ")
        let raw = "\(bloat); __Secure-1PSID=keep_me; SID=also_keep"
        let sanitized = GeminiCookieNormalizer.sanitizedRequestHeader(raw)
        XCTAssertTrue(sanitized.contains("__Secure-1PSID=keep_me"))
        XCTAssertTrue(sanitized.contains("SID=also_keep"))
        XCTAssertLessThanOrEqual(sanitized.utf8.count, GeminiCookieNormalizer.maxRequestCookieBytes + 256)
    }

    func testProviderContinuesToNextCandidateAfterInvalidResponse() async throws {
        let authStore = GeminiAuthStore(
            environment: MockEnvironment(),
            files: MemoryFiles(),
            extractor: StubGeminiCookieExtractor(items: [
                GeminiCookieCandidate(cookieHeader: "__Secure-1PSID=bad_cookie", source: "Chrome"),
                GeminiCookieCandidate(cookieHeader: "__Secure-1PSID=good_cookie", source: "Gemini.app")
            ]),
            dateProvider: FixedDateProvider(value: now)
        )
        let http = MockHTTPClient([
            httpResponse(400, json: "bad"),
            httpResponse(400, json: "bad"),
            httpResponse(400, json: "bad"),
            httpResponse(400, json: "bad"),
            httpResponse(200, json: "<html></html>"),
            httpResponse(200, json: Self.usageBody)
        ])
        let provider = GeminiProvider(
            authStore: authStore,
            client: GeminiUsageClient(http: http),
            dateProvider: FixedDateProvider(value: now)
        )

        let snapshot = try await provider.fetch()
        XCTAssertEqual(snapshot.provider, .gemini)
        XCTAssertEqual(authStore.loadSavedSession()?.source, "Gemini.app")
    }

    func testGeminiFailureMessagesTranslateToSimplifiedChinese() {
        let failure = ProviderFailure(
            .authentication,
            "Not logged in to Gemini. Import your login or paste a Cookie in Settings."
        )
        let detailFailure = GeminiProvider.invalidResponseFailure("HTTP 400")
        L10n.withLanguage(.simplifiedChinese) {
            XCTAssertEqual(
                failure.localizedMessage,
                "未登录 Gemini，请在“设置”中导入登录或粘贴 Cookie。"
            )
            XCTAssertEqual(
                detailFailure.localizedMessage,
                "Gemini 用量响应格式已变更（HTTP 400）。"
            )
        }
    }

    private static func makeBinaryCookies(
        domain: String,
        name: String,
        path: String,
        value: String,
        expiresAt: Date
    ) -> Data {
        let domainBytes = Array(domain.utf8) + [0]
        let nameBytes = Array(name.utf8) + [0]
        let pathBytes = Array(path.utf8) + [0]
        let valueBytes = Array(value.utf8) + [0]

        let headerSize = 56
        let domainOffset = headerSize
        let nameOffset = domainOffset + domainBytes.count
        let pathOffset = nameOffset + nameBytes.count
        let valueOffset = pathOffset + pathBytes.count
        let recordSize = valueOffset + valueBytes.count

        var record = Data()
        func appendLE32(_ v: UInt32) {
            var le = v.littleEndian
            record.append(Data(bytes: &le, count: 4))
        }
        func appendLE64(_ v: UInt64) {
            var le = v.littleEndian
            record.append(Data(bytes: &le, count: 8))
        }
        appendLE32(UInt32(recordSize))
        appendLE32(0)
        appendLE32(5)
        appendLE32(0)
        appendLE32(UInt32(domainOffset))
        appendLE32(UInt32(nameOffset))
        appendLE32(UInt32(pathOffset))
        appendLE32(UInt32(valueOffset))
        appendLE64(0)
        appendLE64(expiresAt.timeIntervalSinceReferenceDate.bitPattern)
        appendLE64(expiresAt.addingTimeInterval(-60).timeIntervalSinceReferenceDate.bitPattern)
        record.append(contentsOf: domainBytes)
        record.append(contentsOf: nameBytes)
        record.append(contentsOf: pathBytes)
        record.append(contentsOf: valueBytes)

        var page = Data([0x00, 0x00, 0x01, 0x00])
        var countLE = UInt32(1).littleEndian
        page.append(Data(bytes: &countLE, count: 4))
        var offsetLE = UInt32(12).littleEndian
        page.append(Data(bytes: &offsetLE, count: 4))
        page.append(record)

        var file = Data([0x63, 0x6F, 0x6F, 0x6B])
        var pagesBE = UInt32(1).bigEndian
        file.append(Data(bytes: &pagesBE, count: 4))
        var pageSizeBE = UInt32(page.count).bigEndian
        file.append(Data(bytes: &pageSizeBE, count: 4))
        file.append(page)
        return file
    }

    private static func encryptChromiumV10(plaintext: Data, key: Data) throws -> Data {
        let iv = Data(repeating: 0x20, count: kCCBlockSizeAES128)
        var outLength = 0
        var outData = Data(repeating: 0, count: plaintext.count + kCCBlockSizeAES128)
        let outCapacity = outData.count
        let status = outData.withUnsafeMutableBytes { outBytes in
            plaintext.withUnsafeBytes { plainBytes in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress,
                            key.count,
                            ivBytes.baseAddress,
                            plainBytes.baseAddress,
                            plaintext.count,
                            outBytes.baseAddress,
                            outCapacity,
                            &outLength
                        )
                    }
                }
            }
        }
        XCTAssertEqual(status, CCCryptorStatus(kCCSuccess))
        outData.count = outLength
        return Data([0x76, 0x31, 0x30]) + outData
    }
}
