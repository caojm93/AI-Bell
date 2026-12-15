import Foundation
import Observation

/// Owned by the sync controller so opening the browser can safely dismiss the menu.
@MainActor @Observable
final class PrivateCloudManager {
    private let defaults: UserDefaults
    private let key = "cloudSync.privateInstance"
    private(set) var instance: PrivateInstance?
    private(set) var accounts: [CloudAccount] = []
    private(set) var plan: CloudPlan?
    private(set) var busy = false
    private(set) var message = ""
    private(set) var failed = false
    private(set) var authorizing = false
    private var api: CloudflareDeployment?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key), let item = try? JSONDecoder().decode(PrivateInstance.self, from: data),
           (try? item.validate()) != nil { instance = item }
    }

    private func save(_ item: PrivateInstance?) {
        instance = item
        if let item { defaults.set(try? JSONEncoder().encode(item), forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }

    func reset() {
        guard !busy || authorizing else { return }
        if authorizing { task?.cancel() }
        expiry?.cancel()
        api = nil
        accounts = []
        plan = nil
        message = ""
        failed = false
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        failed = false
        expiry?.cancel()
        task = Task {
            defer {
                busy = false
                authorizing = false
                task = nil
                if api != nil {
                    expiry = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(600)) } catch { return }
                        self?.reset()
                    }
                }
            }
            do { try await action() }
            catch {
                api = nil
                plan = nil
                accounts = []
                guard !Task.isCancelled else { return }
                failed = true
                message = [message, error.localizedDescription].filter { !$0.isEmpty }.joined(separator: " · ")
            }
        }
    }

    private func authorize(_ tokenOverride: String) async throws -> CloudflareDeployment {
        let manual = tokenOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty { return CloudflareDeployment(token: manual) }
        message = cloudText("Reopen this menu after approval. If authorization fails, cancel and use an API token.", "授权后请重新打开此菜单。若浏览器提示无法授权，可取消后改用 API 令牌。")
        authorizing = true
        defer { authorizing = false }
        let token = try await CloudflareOAuth().login()
        try Task.checkCancellation()
        return CloudflareDeployment(token: token)
    }

    func prepare(token: String = "") {
        guard instance == nil else { return }
        perform {
            let api = try await self.authorize(token)
            self.message = cloudText("Reading accounts…", "正在读取账户…")
            self.accounts = try await api.accounts()
            self.api = api
            self.message = ""
            if self.accounts.count == 1 { try await self.inspect(self.accounts[0].id, api) }
        }
    }

    func select(_ id: String) {
        guard let api, accounts.contains(where: { $0.id == id }) else { return }
        perform { try await self.inspect(id, api) }
    }

    private func inspect(_ id: String, _ api: CloudflareDeployment) async throws {
        message = cloudText("Checking Workers, D1 and workers.dev…", "检查 Workers、D1 和 workers.dev…")
        plan = try await api.plan(account: id)
        message = ""
    }

    func deploy(password: String, scheduled: Bool, sync: CloudSyncController, role: CloudSyncRole, deviceName: String) {
        guard let plan, let api, instance == nil, sync.connection == nil, !sync.isAuthenticating,
              password.count >= 12, password.utf8.count <= 256 else { return }
        perform {
            self.api = nil
            self.accounts = []
            self.plan = nil
            let package = try PrivateCloudPackage.load()
            var item = plan.target
            let setup = UUID().uuidString + UUID().uuidString
            do {
                self.message = cloudText("Creating Worker…", "正在创建独立 Worker…")
                item.workerID = try await api.createWorker(item)
                self.save(item)
                self.message = cloudText("Creating database…", "正在创建独立数据库…")
                item.databaseID = try await api.createDatabase(item)
                self.save(item)
                self.message = cloudText("Initializing D1…", "正在初始化 D1 数据表…")
                try await api.migrate(item, package: package)
                self.message = cloudText("Deploying sync, mobile site and push keys…", "正在部署同步服务、手机网页和推送密钥…")
                try await api.upload(item, package: package, setup: setup)
                if scheduled {
                    self.message = cloudText("Setting up scheduled alerts…", "正在配置定时提醒…")
                    do { try await api.schedule(item); item.scheduled = true }
                    catch { item.scheduled = false }
                }
                self.message = cloudText("Checking the private service…", "正在验证私有云服务…")
                try await api.health(item)
                self.message = cloudText("Creating the owner account…", "正在创建 owner 账号…")
                await sync.authenticate(server: item.address, account: "owner", password: password, role: role,
                                        name: deviceName, registering: true, setup: setup)
                guard sync.connection?.origin.absoluteString == item.address else {
                    throw DeploymentError("Owner sign-in failed.", "私有云账号登录失败。")
                }
                item.version = package.version
                self.save(item)
                self.message = cloudText("Connected. Sign in as owner on your phone.", "已连接，手机请使用 owner 和刚设置的密码登录。")
            } catch {
                let stage = self.message
                if item.workerID != nil {
                    self.message = cloudText("Rolling back…", "正在回滚…")
                    do {
                        try await api.remove(item) { self.save($0) }
                        self.save(nil)
                        self.message = stage + cloudText(" Changes rolled back.", " 已回滚。")
                    } catch {
                        self.message = cloudText("Cleanup incomplete. Retry removal.", "清理未完成，请重试卸载。")
                        throw error
                    }
                }
                throw error
            }
        }
    }

    func update(token: String = "") {
        guard var item = instance, item.ready else { return }
        perform {
            let package = try PrivateCloudPackage.load()
            let api = try await self.authorize(token)
            self.message = cloudText("Verifying resources and applying migrations…", "正在核验资源并升级数据库…")
            try await api.migrate(item, package: package)
            self.message = cloudText("Updating the Worker…", "正在更新 Worker…")
            try await api.upload(item, package: package, setup: nil)
            try await api.health(item)
            item.version = package.version
            self.save(item)
            self.message = cloudText("Updated and verified.", "已更新并验证连接。")
        }
    }

    func uninstall(sync: CloudSyncController, token: String = "") {
        guard let item = instance else { return }
        perform {
            let api = try await self.authorize(token)
            self.message = cloudText("Verifying and removing private resources…", "正在核验并卸载私有云资源…")
            try await api.remove(item) { next in
                self.save(next)
                if next.workerID == nil { sync.removedPrivateService(item.address) }
            }
            self.save(nil)
            self.message = cloudText("Private cloud removed.", "私有云已卸载。")
        }
    }
}
