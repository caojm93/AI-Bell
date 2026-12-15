# AI Bell 安卓客户端

支持 Android 8.0 及以上。用手机打开 [AI Bell](https://usage.growhub.cn/)，下载并安装[安卓版](https://usage.growhub.cn/AI-Bell.apk)，登录 Mac 正在使用的账号。首次注册后，记得在 Mac 菜单栏打开 AI Bell，用同一个账号开启同步。使用自建服务时，先在登录页展开「使用自建服务」，填写与 Mac 一致的 HTTPS 地址。

- 点「桌面小组件」→「添加到桌面」。桌面不支持快捷添加时，长按桌面空白处，选择小组件列表中的 AI Bell。
- 每个小组件可独立点「切换」，依次显示不同 Mac、工具及额度。时间取自 Mac 上次成功读取的时间。到达重置时间后，下次刷新将显示「待更新」。
- 点「刷新」会立即读取云端最新数据。默认后台任务按 15 分钟周期申请运行，具体时间受网络和系统省电影响。进入前台时立即检查，之后每分钟检查一次。云端数据连续不变时，检查间隔逐步延长到 2、4、5 分钟。收到新数据、手动刷新或重新进入前台时恢复初始频率。开启「实时刷新」后，亮屏时即使停留在桌面也每分钟读取一次，最长 2 小时，可提前结束。实时刷新不改变 Mac 获取额度的频率。
- 点「开启通知」并允许权限，收到新的云端提醒后会发出系统通知。安卓客户端在同步时检查提醒，离线或后台受限时会延迟。
- 客户端以查看设备登录，设备密钥经 Android Keystore 加密保存，退出后清空本机读数。离线退出时可在网页「移除设备」撤销云端授权。

## 从旧版升级

AI Bell 0.6.0 沿用原有应用标识，内部版本号从 2 提升至 3。已装旧版的用户直接覆盖安装即可，保留设备登录与小组件设置。升级时请使用相同签名的正式安装包。

## 构建

设置 JDK 17 的 `JAVA_HOME` 和 Android SDK 的 `ANDROID_HOME`，安装 platform 36 与 build-tools 36.0.0。使用其他已安装的构建工具版本时指定 `BUILD_TOOLS`，例如本次使用的 34.0.0。运行以下命令需要 Bash、OpenSSL、zip。

```sh
./android/build.sh
```

生成签名包 `android/build/AI-Bell.apk`，同时复制到 `cloud-sync/public/AI-Bell.apk` 供 Worker 发布。首次构建在 `~/.android/ai-bell` 生成私有签名文件，可通过 `AI_BELL_KEYS` 指定已有签名目录。构建脚本兼容旧版签名目录和环境变量。妥善备份该目录，后续更新须沿用同一签名。构建产物和密钥都不提交到仓库。

## 模拟器联调

```sh
./android/build.sh --local
adb reverse tcp:8787 tcp:8787
adb install -r android/build/AI-Bell-local.apk
```

本地包使用单独签名，允许在「使用自建服务」中输入 `http://127.0.0.1:8787` 对接本地 Worker。正式包仅支持 HTTPS。测试注册、上报、手动刷新、实时刷新、切换、退出清空以及重置后的空状态时使用临时账号。可用 `adb shell cmd jobscheduler run -f cn.growhub.aiusage 1001` 触发后台同步，检查新提醒。
