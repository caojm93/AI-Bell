import CryptoKit
import Foundation

func cloudText(_ en: String, _ zh: String) -> String { L10n.isChinese ? zh : en }

struct DeploymentError: LocalizedError {
    let message: String
    init(_ en: String, _ zh: String) { message = cloudText(en, zh) }
    var errorDescription: String? { message }
    static var mismatch: Self {
        Self("Resource identity changed. Stopped to protect existing services.", "资源身份不匹配，已停止操作以保护已有服务。")
    }
}

struct PrivateCloudPackage: Decodable {
    struct Migration: Decodable { let name, sql: String }
    let version: Int
    let script: String
    let migrations: [Migration]

    static func load() throws -> Self {
        guard let url = Bundle.main.url(forResource: "PrivateCloud", withExtension: "json") else {
            throw DeploymentError("Missing deployment package.", "未找到私有云部署包。")
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

struct PrivateInstance: Codable, Equatable {
    let account, subdomain: String
    private(set) var instance = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    var namespace = String(Int.random(in: 10000000...2147483647))
    var workerID: String?
    var databaseID: String?
    var scheduled = false
    var version = 0
    // A missing marker identifies installations provisioned before the rename.
    private(set) var bellNamespace: Bool? = true
    private var prefix: String { bellNamespace == true ? "ai-bell-" : "ai-usage-" }
    var name: String { prefix + instance.prefix(16) }
    var database: String { name + "-db" }
    var tag: String { prefix + instance }
    var address: String { "https://\(name).\(subdomain).workers.dev" }
    var ready: Bool { version > 0 && workerID != nil && databaseID != nil }

    func validate() throws {
        guard account.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil,
              instance.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil,
              subdomain.range(of: "^[a-z0-9][a-z0-9-]{0,62}$", options: .regularExpression) != nil,
              workerID.map({ $0.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil }) ?? true,
              databaseID.map({ UUID(uuidString: $0) != nil }) ?? true else { throw DeploymentError.mismatch }
    }
}

struct CloudAccount: Identifiable, Decodable {
    let id, name: String
}

struct CloudPlan {
    let target: PrivateInstance
    let workers, databases: Int
    let schedules: Int?
}

@MainActor
final class CloudflareDeployment {
    typealias Object = [String: Any]
    private let session: URLSession
    private let token: String
    private let invalid = CloudSyncError.invalidResponse

    init(token: String, session: URLSession? = nil) {
        self.token = token
        self.session = session ?? URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }

    private func request(_ path: String, _ method: String = "GET", json: Any? = nil,
                         multipart: (Data, String)? = nil) async throws -> Any {
        guard let url = URL(string: "https://api.cloudflare.com/client/v4/" + path) else { throw invalid }
        var req = URLRequest(url: url, timeoutInterval: 45)
        req.httpMethod = method
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let json {
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let (body, boundary) = multipart {
            req.httpBody = body
            req.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: req)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw invalid }
        if status == 204 { return NSNull() }
        let envelope = (try? JSONSerialization.jsonObject(with: data)) as? Object
        guard (200..<300).contains(status), envelope?["success"] as? Bool == true else {
            let code = (envelope?["errors"] as? [Object])?.first?["code"] as? Int
            let detail = "HTTP \(status)" + (code.map { " · \($0)" } ?? "")
            throw DeploymentError("Cloudflare request failed (\(detail)). Check permissions and limits.",
                                  "Cloudflare 请求失败（\(detail)），请检查权限和额度。")
        }
        return envelope?["result"] ?? NSNull()
    }

    func accounts() async throws -> [CloudAccount] {
        var accounts: [CloudAccount] = []
        var page = 1
        while true {
            let result = try await request("accounts?per_page=50&page=\(page)")
            let batch = try JSONDecoder().decode([CloudAccount].self, from: JSONSerialization.data(withJSONObject: result))
            accounts += batch
            if batch.count < 50 { break }
            page += 1
        }
        guard !accounts.isEmpty else { throw DeploymentError("No authorized accounts.", "未找到已授权的账户。") }
        return accounts
    }

    func plan(account: String) async throws -> CloudPlan {
        guard account.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil else { throw invalid }
        let base = "accounts/\(account)/"
        guard let subdomain = try await request(base + "workers/subdomain") as? Object,
              let domain = subdomain["subdomain"] as? String, !domain.isEmpty else {
            throw DeploymentError("Enable workers.dev in Cloudflare first.", "请先在 Cloudflare 开通 workers.dev 子域名。")
        }
        guard let workers = try await request(base + "workers/scripts") as? [Object],
              let databases = try await request(base + "d1/database?per_page=100") as? [Object] else { throw invalid }
        var target = PrivateInstance(account: account, subdomain: domain)
        while workers.contains(where: { $0["id"] as? String == target.name }) ||
              databases.contains(where: { $0["name"] as? String == target.database }) {
            target = PrivateInstance(account: account, subdomain: domain)
        }
        try target.validate()
        // Avoid scanning a large account or fetching any existing script contents.
        var count: Int? = 0
        if workers.count > 10 { count = nil }
        else {
            for worker in workers {
                guard let name = worker["id"] as? String,
                      name.range(of: "^[a-zA-Z0-9_-]+$", options: .regularExpression) != nil,
                      let info = try? await request(base + "workers/scripts/\(name)/schedules") as? Object,
                      let schedules = info["schedules"] as? [Object] else { count = nil; break }
                count? += schedules.count
            }
        }
        return CloudPlan(target: target, workers: workers.count, databases: databases.count, schedules: count)
    }

    private func base(_ item: PrivateInstance) -> String { "accounts/\(item.account)/" }

    func createWorker(_ item: PrivateInstance) async throws -> String {
        try item.validate()
        // Reserve a new Worker with POST before using the name-based script upload endpoint.
        guard item.workerID == nil,
              let worker = try await request(base(item) + "workers/workers", "POST",
                 json: ["name": item.name, "tags": [item.tag]]) as? Object,
              worker["name"] as? String == item.name, let id = worker["id"] as? String else { throw invalid }
        return id
    }

    func createDatabase(_ item: PrivateInstance) async throws -> String {
        try item.validate()
        guard item.databaseID == nil,
              let db = try await request(base(item) + "d1/database", "POST", json: ["name": item.database]) as? Object,
              db["name"] as? String == item.database, let id = db["uuid"] as? String else { throw invalid }
        return id
    }

    func verify(_ item: PrivateInstance) async throws {
        try item.validate()
        if let id = item.workerID {
            guard let worker = try await request(base(item) + "workers/workers/" + id) as? Object,
                  worker["id"] as? String == id, worker["name"] as? String == item.name,
                  worker["tags"] as? [String] == [item.tag] else { throw DeploymentError.mismatch }
            if item.ready {
                guard let settings = try await request(base(item) + "workers/scripts/\(item.name)/settings") as? Object,
                      let bindings = settings["bindings"] as? [Object],
                      bindings.contains(where: { $0["name"] as? String == "INSTANCE_ID" && $0["text"] as? String == item.instance }),
                      bindings.contains(where: { $0["name"] as? String == "DB" && $0["id"] as? String == item.databaseID })
                else { throw DeploymentError.mismatch }
            }
        }
        if let id = item.databaseID {
            guard let db = try await request(base(item) + "d1/database/" + id) as? Object,
                  db["name"] as? String == item.database, db["uuid"] as? String == id else { throw DeploymentError.mismatch }
        }
    }

    private func query(_ item: PrivateInstance, _ sql: String) async throws -> [Object] {
        guard let db = item.databaseID,
              let results = try await request(base(item) + "d1/database/\(db)/query", "POST", json: ["sql": sql]) as? [Object],
              !results.isEmpty, results.allSatisfy({ $0["success"] as? Bool == true }) else { throw invalid }
        return results.last?["results"] as? [Object] ?? []
    }

    func migrate(_ item: PrivateInstance, package: PrivateCloudPackage) async throws {
        try await verify(item)
        guard item.version <= package.version else { throw DeploymentError("Update the Mac app first.", "请先更新 Mac 客户端。") }
        if !item.ready {
            _ = try await query(item, "CREATE TABLE ai_usage_migrations(name TEXT PRIMARY KEY);")
        }
        let installed = try await query(item, "SELECT name FROM ai_usage_migrations;").compactMap { $0["name"] as? String }
        for migration in package.migrations where !installed.contains(migration.name) {
            let name = migration.name.replacingOccurrences(of: "'", with: "''")
            _ = try await query(item, migration.sql + "\nINSERT INTO ai_usage_migrations VALUES ('\(name)');")
        }
    }

    static func module(_ item: PrivateInstance, package: PrivateCloudPackage, setup: String?) throws -> (Data, String) {
        guard let db = item.databaseID, item.workerID != nil, (setup != nil) == !item.ready else { throw DeploymentError.mismatch }
        var bindings: [Object] = [
            ["type": "d1", "name": "DB", "id": db],
            ["type": "plain_text", "name": "INSTANCE_ID", "text": item.instance],
            ["type": "ratelimit", "name": "AUTH_LIMIT", "namespace_id": item.namespace, "simple": ["limit": 20, "period": 60]]
        ]
        if let setup {
            let key = P256.Signing.PrivateKey()
            func encode(_ data: Data) -> String {
                data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            }
            for (name, text) in ["OWNER_SETUP": setup, "VAPID_SUBJECT": item.address,
                                 "VAPID_PUBLIC_KEY": encode(key.publicKey.x963Representation),
                                 "VAPID_PRIVATE_KEY": encode(key.rawRepresentation)] {
                bindings.append(["type": "secret_text", "name": name, "text": text])
            }
        }
        var meta: Object = ["main_module": "index.js", "compatibility_date": "2025-12-01",
                            "compatibility_flags": ["nodejs_compat"], "tags": [item.tag], "bindings": bindings]
        if item.ready { meta["keep_bindings"] = ["secret_text"] }
        let boundary = UUID().uuidString
        var form = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"metadata\"\r\nContent-Type: application/json\r\n\r\n".utf8)
        form.append(try JSONSerialization.data(withJSONObject: meta))
        form.append(Data("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"index.js\"; filename=\"index.js\"\r\nContent-Type: application/javascript+module\r\n\r\n".utf8))
        form.append(Data(package.script.utf8))
        form.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return (form, boundary)
    }

    func upload(_ item: PrivateInstance, package: PrivateCloudPackage, setup: String?) async throws {
        try await verify(item)
        let path = base(item) + "workers/scripts/" + item.name
        _ = try await request(path, "PUT", multipart: Self.module(item, package: package, setup: setup))
        if !item.ready {
            _ = try await request(path + "/subdomain", "POST", json: ["enabled": true, "previews_enabled": false])
        }
    }

    func schedule(_ item: PrivateInstance) async throws {
        try await verify(item)
        _ = try await request(base(item) + "workers/scripts/\(item.name)/schedules", "PUT", json: [["cron": "*/15 * * * *"]])
    }

    func health(_ item: PrivateInstance) async throws {
        try item.validate()
        guard let url = URL(string: item.address + "/v1/config") else { throw invalid }
        var detail = ""
        for attempt in 0..<20 {
            if attempt > 0 { try await Task.sleep(for: .seconds(2)) }
            do {
                let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 6))
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                detail = "HTTP \(status)"
                if status == 200,
                   let config = try? JSONSerialization.jsonObject(with: data) as? Object,
                   config["privateCloud"] as? Bool == true, config["instance"] as? String == item.instance,
                   config["vapidPublicKey"] is String { return }
            } catch { detail = error.localizedDescription }
        }
        throw DeploymentError("Private service could not be verified. Check workers.dev connectivity (\(detail)).", "私有云验证失败，请检查 workers.dev 的网络连接（\(detail)）。")
    }

    func remove(_ item: PrivateInstance, checkpoint: (PrivateInstance) -> Void) async throws {
        try await verify(item)
        var next = item
        if let id = item.workerID {
            _ = try await request(base(item) + "workers/workers/" + id, "DELETE")
            next.workerID = nil
            checkpoint(next)
        }
        if let id = item.databaseID {
            _ = try await request(base(item) + "d1/database/" + id, "DELETE")
            next.databaseID = nil
            checkpoint(next)
        }
    }
}
