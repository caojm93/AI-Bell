# AI Bell 发布

1. 在 AIBell.xcodeproj 的两种构建配置中更新营销版本和递增的构建号，同步 AppVersion.swift 的后备版本。Android 在 AndroidManifest.xml 中更新 versionName 和递增的 versionCode。添加对应的发布说明。
2. 运行 Mac 全量测试。按 [Android 构建说明](../android/README.md) 使用既有签名生成 APK，复制到 dist/v版本号-构建号/AI-Bell.apk。保管好签名文件。
3. 若修改图标，先运行 `swift scripts/generate_app_icon.swift`。按[云端说明](../cloud-sync/README.md)重建并验证私有云包。运行 `./scripts/render_readme_images.sh` 刷新中英文配图。
4. 设置环境变量 `AI_BELL_CODESIGN_IDENTITY` 为本机证书的 SHA-1 指纹，运行 `./scripts/package_release.sh 0.6.0`（替换为当前版本）。脚本构建通用二进制，签名并验证应用、DMG、ZIP，生成校验文件。脚本不进行公证或发布。
5. 核对安装包的签名和版本，发布说明中如实注明公证状态。用已验证的 main 提交打 v 前缀标签，上传三个安装包与对应的 SHA-256 文件到 [GitHub Releases](https://github.com/caojm93/AI-Bell/releases)。核对远端文件哈希。Mac 端从此页面手动更新。
