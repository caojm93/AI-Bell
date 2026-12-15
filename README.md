![AI Bell · AI 额度提醒，常驻菜单栏。右侧为 Claude Code、Codex 和 Gemini 的剩余额度与重置时间示例。](docs/images/overview-zh.png)

<p align="center">
  <a href="https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.dmg"><strong>下载 Mac 版</strong></a>　·　
  <a href="https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.apk"><strong>下载安卓版</strong></a>　·　
  <a href="https://usage.growhub.cn/">打开网页版</a>　·　
  <a href="https://github.com/caojm93/AI-Bell/releases/latest">版本说明</a>　·　
  <a href="README_en.md">English</a>
</p>

# AI Bell

离重置还有三天，周额度只剩 12%？再过十小时就重置，却还有 78% 没用？**AI Bell 会在这两种时候提醒你。**

在 Mac 菜单栏就能看到剩余额度和重置倒计时。只在本机查看，无需注册。想接收周额度提醒或在手机上看用量，再开启云同步。

## 先在 Mac 上查看额度

1. 下载 [DMG](https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.dmg) 或 [ZIP](https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.zip)，把 **AI Bell.app** 放进「应用程序」并打开。支持 macOS 26 及以上的 Apple 芯片和 Intel Mac。
2. 在常用的 AI 工具中登录，在 AI Bell 设置里选择要看的工具。需要补充登录时，按面板提示操作。
3. 点击菜单栏图标，查看各工具的会话额度、周额度和重置时间。默认显示**剩余**比例，也可以切到**已用**。

### 更新 Mac 版

**使用 0.6.0 的用户需要手动升级一次。** 退出 AI Bell，从 [GitHub 发布页](https://github.com/caojm93/AI-Bell/releases/latest) 下载新版 DMG 或 ZIP，替换「应用程序」中的旧版后重新打开。原有设置和账号会保留。

从 0.6.1 起，AI Bell 默认每天向 GitHub 检查一次更新。发现新版时，打开菜单栏面板，点「更新」查看说明并选择是否安装。无需登录云同步账号。

在「设置 → 通用」里可以关闭「自动检查更新」。想立即检查，点设置底部的「检查更新…」。[Sparkle](https://sparkle-project.org/) 会验证更新清单和下载包的签名。

**从旧版迁移**　关闭旧版开机启动并退出旧版。AI Bell 首次打开时，如检测到旧设置，可选择「导入」，复制偏好设置、自建服务配置和已保存的云同步及 Gemini 登录信息。原文件保留。请重新允许通知，过期的登录需要重新验证。

### 首次打开时遇到安全提示

AI Bell 使用 Apple Development 证书签名，尚未经过 Apple 公证。如果 macOS 提示无法验证开发者，或 Apple 无法检查应用是否包含恶意软件，请先确认安装包来自 [AI Bell 发布页](https://github.com/caojm93/AI-Bell/releases/latest)。页面提供同名的 `.sha256` 文件，便于核对下载内容。

确认来源可信、文件完整后，可以只为 AI Bell 添加例外。

1. 在「应用程序」中双击 **AI Bell**。出现上述提示时，点「完成」关闭提示。
2. 打开苹果菜单 →「系统设置」→「隐私与安全性」，向下滚动到「安全性」。
3. 找到 **AI Bell** 被阻止的提示，点「仍要打开」，按系统提示验证身份并确认打开。

找不到「仍要打开」时，先再次双击 AI Bell，再回到设置查看。**如果系统提示应用已损坏或会损坏电脑，请停止安装，不要强行打开。** [查看 Apple 官方说明](https://support.apple.com/zh-cn/102445)

## 设置提醒

在 Mac 点击「登录 / 注册」，选择「官方云」并登录，保留「同步并查看用量」。在[网页版](https://usage.growhub.cn/)用同一账号登录，打开「提醒设置」，选择设备并调整阈值。请在需要接收提醒的设备上允许通知。

![两条模拟提醒。Claude Code 周额度已用 88%，三天后重置。Gemini 周额度已用 22%，十小时后重置。](docs/images/alerts-zh.png)

提醒按**已用**比例判断。上图使用模拟数据，以下是默认规则中的几个例子。

| 何时提醒 | 触发条件 |
| --- | --- |
| 周用量偏高 | 距重置还有 24 小时以上，已用达到 85%。达到 95% 时还会提醒即将耗尽 |
| 周用量偏低 | 距重置 24–48 小时，已用不足 35%。最后 24 小时内，已用不足 60% |
| 数据停止更新 | Mac 连续 45 分钟未上报，或同一工具连续两次登录验证失败 |

偏低提醒默认只在北京时间 09:30–21:30 发送。[查看完整规则与同步频率](cloud-sync/README.md#默认提醒规则)

## 手机和其他 Mac

- **Android 8.0 及以上**　安装 [APK](https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.apk)，登录后点「桌面小组件 → 添加到桌面」。[小组件与刷新频率](android/README.md)
- **iPhone / iPad**　用 Safari 打开[网页版](https://usage.growhub.cn/)，点「分享 → 添加到主屏幕」。从主屏幕打开，登录后点「开启通知」。推送需要 iOS 或 iPadOS 16.4 及以上。
- **其他 Mac**　在「云同步 → 高级设置」选择「仅查看用量」，这台 Mac 会停止采集和上传。两种模式可直接切换，无需退出账号。

至少保留一台运行 AI Bell 的 Mac 选择「同步并查看用量」。手机显示的是 Mac 最近上报的数据。

## 数据放在哪里

AI 工具的登录令牌、Cookie 和 API 密钥留在 Mac 上。开启同步后，所选服务器会收到设备信息、额度读数、重置时间和状态，并保存最近 30 天的小时记录。

你可以使用官方云，也可以在「设置 → 云同步 → 自建 Cloudflare」中通过浏览器授权，确认资源后部署到自己的账户。已有实例可选「已有服务器」并填写地址。[自建与升级指南](cloud-sync/README.md#从-mac-部署到自己的-cloudflare)

## 支持的工具

Claude Code、Codex、Cursor、Antigravity、Gemini、GitHub Copilot、Devin、Grok、Kiro、Z.ai、Command Code、Token Harbor。每种工具可显示的额度周期取决于服务商提供的数据。[各工具的读取方式与限制](docs/provider-contracts.md)

## 开发与致谢

[本地构建与测试](CONTRIBUTING.md) · [设计规范](docs/design.md) · [发布流程](docs/releasing.md) · [安全问题](SECURITY.md)

AI Bell 基于 Burak Gon 的 [AI Usage](https://github.com/burakgon/ai-usage-menubar) 独立开发。感谢上游作者、OpenUsage 及各位贡献者。项目采用 [MIT 许可](LICENSE)，完整版权与第三方说明见 [NOTICE](NOTICE)。
