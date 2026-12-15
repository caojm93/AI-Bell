import Foundation
import XCTest
@testable import AIBell

final class LegacyImportTests: XCTestCase {
    func testImportKeepsOnlyActiveCloudSessionAndNoSystemSettings() throws {
        let suite = "Migration.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let connection = CloudSyncConnection(origin: URL(string: "https://example.test")!,
            id: "test", name: "Mac", role: .viewer, account: "example")
        let data = try JSONEncoder().encode(connection)
        let old: [String: Any] = ["cloudSync.connection": data, "cloudSync.installationID": "old",
                                  "AppleLanguages": ["fr"], "refreshInterval": "old"]
        let files = MemoryFiles([
            LegacyImport.oldDirectory + "cloud-sync-tokens.json": encodedJSON([connection.keychainAccount: "active", "other": "discard"]),
            LegacyImport.oldDirectory + "gemini-auth.json": encodedJSON(GeminiSavedSession(
                cookieHeader: "SID=fixture", source: "Manual", updatedAt: Date()))
        ])
        defaults.set("new", forKey: "refreshInterval")
        try LegacyImport.transfer(old, to: defaults, files: files)
        XCTAssertEqual(defaults.data(forKey: "cloudSync.connection"), data)
        XCTAssertEqual(defaults.string(forKey: "refreshInterval"), "new")
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
        let saved = try files.readText(CloudSyncKeychain.tokenStorePath)
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: Data(saved.utf8)), [connection.keychainAccount: "active"])
        XCTAssertEqual(GeminiAuthStore(files: files).loadSavedSession()?.cookieHeader, "SID=fixture")
    }

    func testLegacyPrivateServerKeepsNameAfterUpgrade() throws {
        let item = PrivateInstance(account: String(repeating: "a", count: 32), subdomain: "test")
        XCTAssertTrue(item.name.hasPrefix("ai-bell-"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        json.removeValue(forKey: "bellNamespace")
        var old = try JSONDecoder().decode(PrivateInstance.self, from: JSONSerialization.data(withJSONObject: json))
        old.version = 3
        XCTAssertEqual(old.name, "ai-usage-" + item.instance.prefix(16))
        XCTAssertEqual(old.tag, "ai-usage-" + item.instance)
    }
}
