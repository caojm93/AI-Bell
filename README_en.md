![AI Bell · AI quota alerts in your menu bar. Example allowances and reset times for Claude Code, Codex and Gemini.](docs/images/overview-en.png)

<p align="center">
  <a href="https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.dmg"><strong>Download for Mac</strong></a> ·
  <a href="https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.apk"><strong>Download for Android</strong></a> ·
  <a href="https://usage.growhub.cn/">Open web app</a> ·
  <a href="https://github.com/caojm93/AI-Bell/releases/latest">Release notes</a> ·
  <a href="README.md">简体中文</a>
</p>

# AI Bell

Only 12% of your weekly quota left with three days to go? Still have 78% left ten hours before it resets? **AI Bell can remind you in both cases.**

Check the amount left and the time until reset in your Mac menu bar. Local viewing needs no AI Bell account. Turn on cloud sync for weekly alerts and phone access.

## Start on your Mac

1. Download the [DMG](https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.dmg) or [ZIP](https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.zip). Move **AI Bell.app** to Applications and open it. Requires macOS 26 or later on Apple silicon or Intel.
2. Sign in to the AI tools you use and choose them in AI Bell settings. Follow any additional sign-in prompts in the panel.
3. Click the menu bar icon to check session and weekly quotas and their reset times. The default shows the percentage **left**. You can switch to **used**.

### Updating on Mac

**Version 0.6.0 needs one manual upgrade.** Quit AI Bell, download the latest DMG or ZIP from [GitHub Releases](https://github.com/caojm93/AI-Bell/releases/latest), replace the copy in Applications and reopen it. Your settings and account stay in place.

Starting with 0.6.1, AI Bell checks GitHub daily by default. When a new version is available, click **Update** in the menu bar panel to read the release notes and choose whether to install. No cloud account is required.

Turn off **Automatically check for updates** under Settings → General, or click **Check for Updates…** at the bottom of Settings at any time. [Sparkle](https://sparkle-project.org/) verifies both the feed and the downloaded archive.

**Moving from an earlier app?** Disable its launch at login and quit it first. If AI Bell finds your previous settings on first launch, choose **Import** to copy preferences, private server configuration and saved cloud and Gemini sessions. The original files stay in place. Allow notifications again and renew expired sessions if prompted.

### If macOS blocks the first launch

AI Bell is signed with an Apple Development certificate and has not been notarized. If macOS cannot verify the developer or Apple cannot check the app for malicious software, first confirm that your download came from [AI Bell Releases](https://github.com/caojm93/AI-Bell/releases/latest). Each download has a matching `.sha256` file for checking its integrity.

If you trust the source and have confirmed the file is intact, you can make an exception for AI Bell alone.

1. Double-click **AI Bell** in Applications. If you see one of the warnings above, click **Done** to dismiss it.
2. Open Apple menu → **System Settings** → **Privacy & Security**. Scroll down to **Security**.
3. Find the message about **AI Bell** and click **Open Anyway**. Authenticate if prompted and confirm that you want to open the app.

If **Open Anyway** is missing, try opening AI Bell again and return to Settings. **If macOS says the app is damaged or will damage your computer, stop the installation.** [Read Apple’s guidance](https://support.apple.com/en-us/102445)

## Set up alerts

Click the sign-in button on your Mac, choose the hosted cloud and keep this Mac set to sync and view usage. Sign in to the [web app](https://usage.growhub.cn/) with the same account to choose devices and thresholds in alert settings. Allow notifications on each device you want to hear from.

![Sample notifications for Claude Code at 88% used with three days to go, and Gemini at 22% used with ten hours to go.](docs/images/alerts-en.png)

Alerts use the percentage **used**. The illustration uses sample data. Here are some default triggers.

| Alert | When it fires |
| --- | --- |
| High weekly usage | At least 85% used with more than 24 hours left. A separate warning applies at 95% |
| Low weekly usage | Under 35% used with 24–48 hours left, or under 60% in the final 24 hours |
| Stale data | A Mac has gone 45 minutes without reporting, or the same tool has failed authentication twice in a row |

Low-usage reminders are limited to 09:30–21:30 in Asia/Shanghai by default. [Full rules and refresh intervals](cloud-sync/README.md#默认提醒规则)

## On your phone or another Mac

- **Android 8.0 or later** — Install the [APK](https://github.com/caojm93/AI-Bell/releases/latest/download/AI-Bell.apk), sign in and add the home screen widget. [Widget guide](android/README.md)
- **iPhone or iPad** — Open the [web app](https://usage.growhub.cn/) in Safari. Choose Share → Add to Home Screen. Open it from the new icon, sign in and enable notifications. Push requires iOS or iPadOS 16.4 or later.
- **Another Mac** — Select view-only mode under advanced cloud settings to stop local collection and uploads. Switch modes without signing out.

Keep AI Bell running on at least one Mac in sync and view mode. Phones display the latest readings reported by your Mac.

## Where your data lives

Provider tokens, cookies and API keys stay on your Mac. With sync enabled, your chosen server receives device details, quota readings, reset times and status. It keeps 30 days of hourly history.

Use the hosted service, authorize Cloudflare in your browser and deploy to your account from Mac settings, or enter the URL of an existing server. [Private deployments and upgrades](cloud-sync/README.md#从-mac-部署到自己的-cloudflare)

## Supported tools

Claude Code, Codex, Cursor, Antigravity, Gemini, GitHub Copilot, Devin, Grok, Kiro, Z.ai, Command Code and Token Harbor. Available quota periods vary by provider. [Data sources and limitations](docs/provider-contracts.md)

## Development and credits

[Build and test](CONTRIBUTING.md) · [Design](docs/design.md) · [Releases](docs/releasing.md) · [Security](SECURITY.md)

AI Bell is an independent continuation of [AI Usage](https://github.com/burakgon/ai-usage-menubar) by Burak Gon. Thanks to the upstream contributors and OpenUsage. See the [MIT license](LICENSE) and [third-party notices](NOTICE).
