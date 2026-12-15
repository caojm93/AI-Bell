# AI Bell 云同步

## 在手机上查看额度

1. **在 Mac 开启同步**。打开菜单栏的 AI Bell，点「登录 / 注册」。首次使用选「注册」，设置账号和至少 12 个字符的密码。已有账号直接登录。保持 Mac 上的 AI Bell 运行。
2. **用手机扫码**。点菜单栏的「手机版」或「设置 → 云同步」，扫描页面中的二维码，也可以直接打开 [usage.growhub.cn](https://usage.growhub.cn/)。二维码只包含服务地址。也可以先在网页或安卓客户端注册，再回 Mac 登录同一账号。
3. **安卓**。下载[安卓客户端](https://usage.growhub.cn/AI-Bell.apk)，登录后点「桌面小组件 → 添加到桌面」。可手动刷新，或开启 2 小时的亮屏每分钟刷新。点「开启通知」接收用量提醒。[更新频率和构建说明](../android/README.md)
4. **iPhone 和 iPad**。用 Safari 打开网页，点「分享 → 添加到主屏幕」，从主屏幕图标打开，登录并点「开启通知」，允许后发送测试提醒。需要 iOS 或 iPadOS 16.4 及以上版本。[Apple Web Push 说明](https://developer.apple.com/documentation/usernotifications/sending-web-push-notifications-in-web-apps-and-browsers)

在网页「提醒设置」可选择 Mac、调整提醒类型、比例和时间。网页会话有效期为 30 天。Mac 的系统通知需要 AI Bell 在后台运行。

## 账号和数据

- 用户名为 3–32 位英文字母、数字、下划线或连字符，首位须为字母或数字。旧账号可继续使用邮箱和登录密钥。
- 「高级设置」常驻显示。选择「同步并查看用量」会上报本机用量，查看其他 Mac 时也会继续同步。选择「仅查看用量」后，本机停止采集和上报，只显示同账号其他 Mac 的数据。至少需要一台 Mac 选择「同步并查看用量」。登录后可直接切换方式，保留原设备及历史数据。旧版自建服务需先升级到 v2，在「已有服务器」中可填写自建服务地址。退出登录会停止这台设备的同步，保留历史。网页「移除设备」会删除该设备的云端数据。
- 客户端使用每个账号独立的随机盐和 PBKDF2-HMAC-SHA256 派生验证值，Worker 只存验证值的哈希。AI 工具的令牌、Cookie、API key、原始响应和工作内容留在 Mac 上。

## 默认提醒规则

- **偏高**。已用达到 85% 且距重置超过 24 小时，或周期已过 15% 且已用比例高出采集时的周期进度 25 个百分点以上。已用达到 95% 时发即将耗尽提醒。每个额度周期按严重程度去重。
- **偏低**。距重置 24–48 小时且已用低于 35%，或距重置不足 24 小时且已用低于 60%。这两个阶段各发一次。默认仅在 Asia/Shanghai 09:30–21:30 发送偏低提醒。
- **设备状态**。采集设备连续 45 分钟未上报时提醒离线。同一 Agent 连续两次采集返回认证失败时提醒重新登录。
- **实时性**。采集成功的读数出现实质变化时上报，无变化时每 10 分钟发送一次心跳。在已登录设备离线、采集失败、样本过旧或额度已重置时，规则会跳过当前用量判断。

## 同步频率

- Mac、前台网页和安卓普通前台默认每分钟检查一次。云端连续返回 304 时，检查间隔逐步延长到 2、4、5 分钟。收到新数据或手动刷新后恢复每分钟检查。网页在后台暂停，回到前台立即检查。
- Mac 上的额度变化仍会触发上报。额度不变时保留原有 10 分钟心跳，避免误报离线。安卓桌面实时刷新模式仍按每分钟检查，普通后台任务仍由系统按 15 分钟周期调度。
- 304 可以减少响应体积，但仍触发 Worker 和数据库查询。减少轮询次数才能同时减少这两项用量。

## 从 Mac 部署到自己的 Cloudflare

在「设置 → 云同步」里选择「自建 Cloudflare」。已登录时先退出，原服务器历史会保留，切换不会自动迁移旧数据。首次使用 Cloudflare Workers 请先在 Cloudflare 控制台开通 workers.dev。

1. 点「授权 Cloudflare 并检查环境」。浏览器授权后重新打开菜单，有多个账户时选择目标账户。若发行方尚未开放 OAuth，可展开「改用 API 令牌」，使用仅限此账户的短期令牌。所需权限见[授权说明](../docs/cloudflare-oauth.md)。
2. 确认独立地址和新增资源，为唯一账号 `owner` 设置密码，点「部署并开启同步」。手机扫码打开私有站点，使用相同账号和密码。安卓客户端需填写私有站点的 HTTPS 地址。
3. 在部署的 Mac 上点「更新服务器」可应用随 App 附带的版本并保留数据库及推送密钥。卸载需要确认，会删除该实例的 Worker 和 D1。卸载 App 不会删除 Cloudflare 资源。管理记录只保存在这台 Mac，其他设备可通过「已有服务器」登录。

每次部署创建一个独立 Worker、一个 D1 数据库和可选的定时任务。账户请求、存储与读写额度共享，检查结果仅反映读取到的资源数量。未读取到的配额不会推断为可用。定时任务不可用时仍可同步，离线提醒、定时重试和定期清理会受影响。自建站点的网页和图标由 Worker 提供，也会消耗请求额度。

开发时修改服务端、迁移、网页或打包脚本后，在此目录运行 `npm ci`、`npm run bundle:private` 和 `npm test`，提交更新后的 `AIBell/PrivateCloud.json`。发布新版本时递增打包脚本中的版本号，仅追加兼容旧版本的迁移。安装后用户无需 Node.js 或 Wrangler。

## 手动部署 Cloudflare

Cloudflare 从 `public/` 直接分发网页、脚本、图标和 APK，静态响应头由 `public/_headers` 设置。只有 `/v1/*` 配置为优先执行 Worker，未匹配到文件的其他路径也可能进入 Worker 返回 404。D1 保存账号会话、设备、最新快照、最近 30 天的小时历史和提醒。Cron 每 15 分钟检查周期临期、设备离线和待重试的推送。

发布前按[安卓构建说明](../android/README.md)生成签名包，或将现有的正式签名包放入 `cloud-sync/public/AI-Bell.apk`。旧版下载链接通过 `public/_redirects` 跳转到新包，旧 APK 和本地调试包由 `.assetsignore` 排除。

使用官方云或在 Mac 上一键自建的用户无需执行以下操作。客户端通过 HTTPS 登录，Worker 通过 `DB` 绑定访问 D1。

仓库中的 `wrangler.toml` 只用于本地开发和构建自建云包。正式部署读取同目录的 `wrangler.production.toml`，该文件由 Git 忽略。请在部署机器上妥善备份，换机器时先恢复。密钥通过 Wrangler Secrets 设置，不要写入配置文件。

**已有服务升级**时使用原有配置，核对 Cloudflare 账户、Worker 名称、域名、`DB` 绑定的数据库名称和 ID、限流命名空间及定时任务。保留推送密钥和已有的 `SYNC_ACCOUNTS`，直接执行下方的发布步骤。不要为已有服务重新建库、重新生成密钥或用模板覆盖配置。

### 首次手动部署

在 Cloudflare 和 Wrangler 中使用同一账号。需要 Node.js 22.12 或更新版本。在没有正式配置的新项目中运行以下命令。

```sh
cd cloud-sync
npm ci
npx wrangler login
cp -n wrangler.toml wrangler.production.toml
npx wrangler d1 create ai-bell-sync --config wrangler.production.toml
npm run vapid
```

在 `wrangler.production.toml` 中填写自己的 Worker 名称、`database_name` 和 D1 返回的 `database_id`，保留 `binding = "DB"`。将 `workers_dev` 设为 `true` 或配置自己的自定义域名。选择此账户下独立的限流命名空间。若 Wrangler 提示自动添加绑定，请保留一个 `DB` 绑定即可。

### 发布与升级

在 `cloud-sync/` 安装依赖并登录 Wrangler 后，先预览并核对目标，再应用远程迁移和发布。请使用下列脚本，避免直接发布本地开发配置。

```sh
npm run deploy -- --dry-run
npm run migrate:remote
npm run deploy
```

仅首次部署时，按提示分别填入生成的 VAPID 公钥、私钥和联络地址（如 `mailto:you@example.com`）。

```sh
npx wrangler secret put VAPID_PUBLIC_KEY --config wrangler.production.toml
npx wrangler secret put VAPID_PRIVATE_KEY --config wrangler.production.toml
npx wrangler secret put VAPID_SUBJECT --config wrangler.production.toml
```

- [Cloudflare Workers 静态资源与 API 路由](https://developers.cloudflare.com/workers/static-assets/routing/worker-script/)
- [Cloudflare Cron Triggers](https://developers.cloudflare.com/workers/configuration/cron-triggers/)

## 本地验证

```sh
npm ci
npx wrangler d1 migrations apply DB --local
npm run dev
```

在浏览器打开 `http://127.0.0.1:8787`。Mac App 也可用这个本机地址配对。把两个测试账号的哈希合并写入 `.dev.vars` 中的 `SYNC_ACCOUNTS`，再执行以下检查。集成测试使用临时测试账号的邮箱及原始登录密钥，格式为 JSON 对象。测试会修改这些账号的提醒设置。

```sh
npm run check
npm test
SYNC_TEST_ORIGIN=http://127.0.0.1:8787 SYNC_TEST_KEYS=/path/to/test-login-keys.json npm test
```
