# AI Bell 私有云的 Cloudflare 授权

发行方只需注册一次 OAuth 客户端。用户从 Mac 打开系统浏览器，在 Cloudflare 页面选择账户并授权。用户的 Mac 直接访问 Cloudflare，日常同步不需要账户管理授权。

## 发行方配置

在 [Cloudflare 控制台](https://dash.cloudflare.com/) 的 **Manage Account → OAuth clients → Create client** 中创建客户端。需要所在账户的 OAuth Client Write 或管理员权限。[Cloudflare 客户端创建说明](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/)

| 字段 | 值 |
| --- | --- |
| Client name | AI Bell |
| Response type | `code` |
| Grant type | `authorization_code` |
| Token endpoint authentication | `none` |
| PKCE | `S256` |
| Redirect URL | `http://127.0.0.1:48432/oauth/callback` |
| 必需权限 | `account-settings.read`、`workers-scripts.admin`、`d1.write` |

回调地址须逐字匹配，勿将 IP 换为 localhost 或添加末尾斜杠。Cloudflare 仪表盘对应权限为 Account Settings Read、Workers Admin、D1 Write。权限 ID 可用 [OAuth scopes API](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/#select-scopes) 核对。

根据 [Cloudflare Workers 权限表](https://developers.cloudflare.com/workers/authorization/workers/)，Workers Editor 只能编辑和发布现有 Worker，无法新建或删除。首次安装需要新建，失败回滚和卸载需要删除，因此仅请求一个 Workers 权限，即产品级 Workers Admin。该权限包含[脚本子域名](https://developers.cloudflare.com/api/resources/workers/subresources/scripts/subresources/subdomain/methods/create/)和[定时任务](https://developers.cloudflare.com/api/resources/workers/subresources/scripts/subresources/schedules/methods/update/)的管理权限。Worker 和 D1 的授权可能覆盖所选账户下的同类资源。无需 DNS、Zone、账单管理或离线授权。

将公开的 Client ID 写入构建产物的 `Info.plist` 字段 `CloudflareOAuthClientID`。禁止填写 Client Secret、Wrangler 客户端 ID、API Token 或用户授权凭据。字段缺失或为空时 App 无法启动 OAuth。测试时可先使用 Private 客户端，仅所属账户成员能授权。

要让其他用户安装后直接使用，发行方须补齐名称、Logo、Client URL 和权限，按控制台提示完成 Client URL 域名验证，再将应用可见性设为 Public。Cloudflare 不允许从 Public 切回 Private。[官方发布条件](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/#private-and-public-clients)

## 验收与故障定位

1. 从 Mac 发起部署，确认系统浏览器打开 [Cloudflare 授权端点](https://developers.cloudflare.com/fundamentals/oauth/integrate-with-cloudflare/)，仅请求上述三个 scope。
2. 拒绝授权时，Mac 应停止流程，不创建资源。关闭浏览器页面后，等待最多 5 分钟会超时。
3. 重新授权，检查登录后能读取所选测试账户，再验证部署。对外发行前，用非客户端所属账户复测。
4. 回调失败时，检查注册 URL、客户端可见性和本机端口 48432 是否已占用。授权只监听 IPv4 回环地址，端口占用时不会自动切换。回调验证随机 state，Mac 用一次性 PKCE verifier 换取令牌。登录模块不持久化令牌。
