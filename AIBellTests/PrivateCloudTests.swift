import Foundation
import XCTest
@testable import AIBell

final class PrivateCloudTests: XCTestCase {
    private func makeItem() -> PrivateInstance {
        var item = PrivateInstance(account: String(repeating: "a", count: 32), subdomain: "test")
        item.workerID = String(repeating: "b", count: 32)
        item.databaseID = UUID().uuidString
        return item
    }

    private func assertDatabaseBinding(in form: Data, expectedID: String) throws {
        let start = try XCTUnwrap(form.range(of: Data("\r\n\r\n".utf8))).upperBound
        let end = try XCTUnwrap(form[start...].range(of: Data("\r\n--".utf8))).lowerBound
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: form[start..<end]) as? [String: Any])
        let bindings = try XCTUnwrap(metadata["bindings"] as? [[String: Any]])
        let databases = bindings.filter { $0["type"] as? String == "d1" }
        XCTAssertEqual(databases.count, 1)
        XCTAssertEqual(databases.first?["name"] as? String, "DB")
        XCTAssertEqual(databases.first?["id"] as? String, expectedID)
    }

    @MainActor
    func testUpgradeRetainsKeysAndUsesOnlyPrivateResources() throws {
        var item = makeItem()
        let databaseID = try XCTUnwrap(item.databaseID)
        let package = try PrivateCloudPackage.load()
        let (create, _) = try CloudflareDeployment.module(item, package: package, setup: "temporary-setup")
        let initial = String(decoding: create, as: UTF8.self)
        XCTAssertTrue(initial.contains("temporary-setup"))
        XCTAssertTrue(initial.contains(item.instance))
        try assertDatabaseBinding(in: create, expectedID: databaseID)
        item.version = package.version
        let stored = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(PrivateInstance.self, from: stored), item)
        let (updated, _) = try CloudflareDeployment.module(item, package: package, setup: nil)
        try assertDatabaseBinding(in: updated, expectedID: databaseID)
        let metadata = String(decoding: updated, as: UTF8.self).components(separatedBy: "name=\"index.js\"")[0]
        XCTAssertTrue(metadata.contains("keep_bindings"))
        XCTAssertFalse(metadata.contains("VAPID_PRIVATE_KEY"))
        XCTAssertFalse(metadata.contains("temporary-setup"))
        XCTAssertThrowsError(try CloudflareDeployment.module(item, package: package, setup: "replace"))
    }

    @MainActor
    func testRemovalStopsBeforeDeleteForMismatchedWorker() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WrongWorker.self]
        let api = CloudflareDeployment(token: "test", session: URLSession(configuration: config))
        do {
            try await api.remove(makeItem()) { _ in XCTFail("No resource should be removed") }
            XCTFail("A different Worker must block removal")
        } catch let error as DeploymentError {
            XCTAssertEqual(error.message, DeploymentError.mismatch.message)
        }
    }

    func testRejectsInvalidResourcePaths() throws {
        var item = makeItem()
        XCTAssertNoThrow(try item.validate())
        item.workerID = "../existing"
        XCTAssertThrowsError(try item.validate())
        item = makeItem()
        item.databaseID = "../../database"
        XCTAssertThrowsError(try item.validate())
        XCTAssertThrowsError(try PrivateInstance(account: item.account, subdomain: "other.example/").validate())
    }
}

private final class WrongWorker: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTAssertEqual(request.httpMethod, "GET")
        let url = request.url!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("""
            {"success":true,"result":{"id":"\(url.lastPathComponent)","name":"existing-production","tags":[]}}
            """.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
