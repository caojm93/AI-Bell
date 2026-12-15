import SwiftUI

struct PrivateCloudView: View {
    let sync: CloudSyncController
    @Binding var role: CloudSyncRole
    @Binding var deviceName: String
    private enum Field { case token, password, confirmation }
    @FocusState private var focus: Field?
    @State private var password = ""
    @State private var confirmation = ""
    @State private var scheduled = true
    @State private var token = ""
    @State private var manual = false
    @State private var confirming = false
    private var manager: PrivateCloudManager { sync.privateCloud }

    private var alternative: some View {
        DisclosureGroup(cloudText("Use an API token instead", "改用 API 令牌"), isExpanded: $manual) {
            VStack(alignment: .leading, spacing: 5) {
                Text(cloudText("Use a short-lived token for just this account with Workers Admin, D1 Write and Account Settings Read.",
                               "仅为目标账户创建短期令牌，授权 Workers Admin、D1 Write、Account Settings Read。"))
                SecureField("Cloudflare API Token", text: $token)
                    .focused($focus, equals: .token)
                    .usageField(isFocused: focus == .token)
                Link(cloudText("Create token", "创建令牌"), destination: URL(string: "https://dash.cloudflare.com/profile/api-tokens")!)
            }
        }
        .onChange(of: manual) { _, _ in token = "" }
    }

    private var missingToken: Bool { manual && token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if manager.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    if manager.authorizing { Button(cloudText("Cancel", "取消"), action: manager.reset) }
                }
            } else if let item = manager.instance {
                Text(item.address).font(.callout).textSelection(.enabled)
                if item.ready {
                    Text(cloudText("Server v\(item.version) · Sign in as owner", "服务端 v\(item.version) · 登录账号 owner"))
                    if !item.scheduled {
                        Text(cloudText("Scheduled alerts are off. Sync is available.", "定时提醒未启用，同步可正常使用。"))
                            .foregroundStyle(UsagePalette.warning)
                    }
                } else {
                    Text(cloudText("Installation incomplete. Remove the remaining resources before retrying.", "安装未完成，请先清理剩余资源再重试。"))
                }
                alternative
                HStack {
                    if item.ready {
                        Button(cloudText("Update server", "更新服务器")) {
                            manager.update(token: token)
                            token = ""
                        }.disabled(missingToken)
                    }
                    Link(cloudText("Dashboard", "控制台"), destination: URL(string: "https://dash.cloudflare.com/\(item.account)/workers-and-pages")!)
                    Spacer()
                    Button(cloudText("Uninstall", "卸载"), role: .destructive) { confirming = true }.disabled(missingToken)
                }
                .confirmationDialog(cloudText("Delete this Worker and database?", "删除这台服务器及其数据库？"),
                                    isPresented: $confirming, titleVisibility: .visible) {
                    Button(cloudText("Delete Worker and all data", "删除 Worker 和全部私有云数据"), role: .destructive) {
                        manager.uninstall(sync: sync, token: token)
                        token = ""
                    }
                } message: {
                    Text(item.name + " · " + item.database + "\n" + cloudText("All devices will lose access. This cannot be undone.", "所有设备将失去访问权限，历史数据无法恢复。"))
                }
            } else if let plan = manager.plan {
                Text(manager.accounts.first { $0.id == plan.target.account }?.name ?? plan.target.account)
                    .font(.headline)
                Text(plan.target.address).textSelection(.enabled)
                let count = plan.schedules.map(String.init) ?? cloudText("unknown", "未获取")
                Text(cloudText("Found \(plan.workers) Workers, \(plan.databases) D1 databases, \(count) schedules. Adds one Worker and one database.",
                               "检测到 \(plan.workers) 个 Worker、\(plan.databases) 个 D1、\(count) 个定时任务。将新增 1 个 Worker 和 1 个数据库。"))
                Text(cloudText("Remaining request and D1 quotas unknown. Usage is shared and may incur charges.",
                               "请求及 D1 剩余额度未获取。用量与已有服务共享，超额可能产生费用。")).foregroundStyle(UsagePalette.warning)
                Toggle(cloudText("Add one scheduled alert task", "新增 1 个定时提醒任务"), isOn: $scheduled)
                    .toggleStyle(.switch).controlSize(.small)
                    .onAppear { scheduled = (plan.schedules ?? 0) < 5 }
                Text(cloudText("Set a password for owner (12+ characters). Public registration is disabled.",
                               "为 owner 设置至少 12 位密码，手机登录也用这个密码。私有云不开放注册。"))
                HStack {
                    SecureField(L10n.tr("Password"), text: $password)
                        .focused($focus, equals: .password)
                        .usageField(isFocused: focus == .password)
                    SecureField(L10n.tr("Confirm password"), text: $confirmation)
                        .focused($focus, equals: .confirmation)
                        .usageField(isFocused: focus == .confirmation)
                }
                SyncOptions(role: $role, deviceName: $deviceName)
                if password.utf8.count > 256 {
                    Text(CloudSyncError.weakPassword.localizedDescription).foregroundStyle(UsagePalette.warning)
                }
                if !confirmation.isEmpty && password != confirmation {
                    Text(L10n.tr("The passwords do not match.")).foregroundStyle(UsagePalette.warning)
                }
                HStack {
                    Button(cloudText("Cancel", "取消"), action: manager.reset)
                    Spacer()
                    Button(role.sharesUsage ? cloudText("Deploy and sync", "部署并开启同步") : cloudText("Deploy and view", "部署并查看用量")) {
                        manager.deploy(password: password, scheduled: scheduled, sync: sync, role: role, deviceName: deviceName)
                        password = ""
                        confirmation = ""
                    }
                    .buttonStyle(UsageButtonStyle(.primary))
                    .disabled(password.count < 12 || password.utf8.count > 256 || password != confirmation)
                }
            } else if !manager.accounts.isEmpty {
                Text(cloudText("Choose a Cloudflare account", "选择 Cloudflare 账户"))
                ForEach(manager.accounts) { account in Button(account.name) { manager.select(account.id) } }
                Button(cloudText("Cancel", "取消"), action: manager.reset)
            } else {
                Text(cloudText("Deploy a private sync service and mobile site in your Cloudflare account. Enable workers.dev first.",
                               "在自己的 Cloudflare 账户中部署同步服务和手机网页。请先开通 workers.dev。"))
                Text(cloudText("Requires Workers Admin, D1 Write and account read access. These permissions cover the account. Management tokens stay in memory on this Mac.",
                               "需要账户级 Workers 管理、D1 读写和账户只读权限。管理令牌仅在本机内存中短暂使用。"))
                    .foregroundStyle(UsagePalette.muted)
                alternative
                HStack {
                    Button(manual ? cloudText("Check account", "检查账户") : cloudText("Connect Cloudflare", "授权 Cloudflare 并检查环境")) {
                        manager.prepare(token: token)
                        token = ""
                    }
                    .buttonStyle(UsageButtonStyle(.primary))
                    .disabled(missingToken)
                    Link(cloudText("Dashboard", "控制台"), destination: URL(string: "https://dash.cloudflare.com/")!)
                }
            }
            if !manager.message.isEmpty {
                Text(manager.message).foregroundStyle(manager.failed ? UsagePalette.warning : UsagePalette.muted)
            }
        }
        .buttonStyle(UsageButtonStyle(.secondary))
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(sync.isSigningOut || sync.isAuthenticating)
    }
}
