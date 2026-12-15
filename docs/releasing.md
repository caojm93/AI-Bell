# AI Bell 发布

## 发布前

每次新克隆仓库后先运行 `./scripts/install_hooks.sh`，启用本仓库的提交前密钥扫描。用 `git hook run pre-commit` 可手动检查已暂存的改动。其他机器不会自动继承这台 Mac 的 Git 配置。

1. 在 AIBell.xcodeproj 的两种构建配置中更新营销版本和递增的构建号，同步 AppVersion.swift 的后备版本。Sparkle 按构建号判断是否有新版本。写好 `docs/releases/版本号.md`，说明会嵌入签名清单。
2. 运行 Mac 全量测试。如果 Android 有更新，在 AndroidManifest.xml 中递增 versionCode、更新 versionName，按 [Android 构建说明](../android/README.md) 使用既有签名生成 APK。否则沿用上一版已核验的 APK，在发布说明中注明。打包前将它放到 `dist/v版本号-构建号/AI-Bell.apk`。
3. 若修改图标，先运行 `swift scripts/generate_app_icon.swift`。按[云端说明](../cloud-sync/README.md)重建并验证私有云包。运行 `./scripts/render_readme_images.sh` 刷新中英文配图。

## Mac 签名与打包

在原签名 Mac 上设置环境变量 `AI_BELL_CODESIGN_IDENTITY` 为代码签名证书的 SHA-1 指纹。另有一把 Ed25519 私钥保存在登录钥匙串的 `AI Bell · Sparkle release signing key` 项中，请妥善备份。客户端只包含 `SUPublicEDKey` 公钥。已发布的 AI Bell 不要重新执行 `--initialize`，更换公钥会导致已有客户端无法验证更新。独立分发的分支需要配置自己的标识、更新地址和密钥。

运行 `./scripts/package_release.sh 0.6.1`（替换为当前版本）。脚本构建通用应用，逐层签名 Sparkle 和主程序，生成 DMG、ZIP、签名的 `appcast.xml` 以及安装包的 SHA-256 文件。发布工具核对公钥和 `generate_appcast` 的 SHA-256 后通过匿名管道传递签名密钥。升级 Sparkle 时同步检查 SwiftPM 锁文件和 `scripts/sparkle_release.swift` 中固定的工具摘要。

脚本不会公证或上传。核对版本、签名及公证状态后再发布。更新说明或安装包有变化时重新打包，直接编辑 XML 会使签名失效。

Release 构建将源码和临时目录映射为相对路径，签名前清除链接器调试信息。打包脚本会用 Python 3 检查签名后的应用、ZIP 内容、只读挂载的 DMG 和更新清单。发现本机登录名、用户目录或项目路径就停止发布文件的生成。遇到拦截时请修正产生路径的构建步骤或资源，重新打包并验签。需要试打包时设置 `AI_BELL_DIST_DIR` 指向单独的输出目录，以免覆盖已有发布文件。

## GitHub Releases

将测试通过的 main 提交和对应的 v 前缀标签推送至 GitHub。每个标为 Latest 的版本都要附上更新清单、三个安装包和三个校验文件，确保 [Mac 更新地址](https://github.com/caojm93/AI-Bell/releases/latest/download/appcast.xml) 和 README 下载链接持续可用。仅更新 Android 时保留已签名的 Mac 清单和安装包。清单指向对应版本标签下的 ZIP，请勿覆盖已发布的文件。

以下命令以 0.6.1 为例。发布后核对远端七个文件的 SHA-256，在空目录下载公开清单和 ZIP，再用应用中的公钥验证。

```bash
version=0.6.1
out=dist/v$version-40
gh release create "v$version" --verify-tag --latest --title "AI Bell v$version" \
    --notes-file "docs/releases/$version.md" "$out"/appcast.xml \
    "$out"/AI-Bell.{dmg,zip,apk,dmg.sha256,zip.sha256,apk.sha256}

check=$(mktemp -d)
curl -fsSL https://github.com/caojm93/AI-Bell/releases/latest/download/appcast.xml -o "$check/appcast.xml"
gh release download "v$version" --pattern AI-Bell.zip --dir "$check"
ditto -x -k "$out/AI-Bell.zip" "$check/local"
swift scripts/verify_update.swift "$check/local/AI Bell.app/Contents/Info.plist" \
    "$check/appcast.xml" "$check/AI-Bell.zip"
```
