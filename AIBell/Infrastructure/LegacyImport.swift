import AppKit

/// The new application has its own preferences domain and private storage.
/// Transfer only settings and the active session after an explicit first-run choice.
enum LegacyImport {
    private static let completed = "migration.firstLaunch.v1"
    private static let oldDomain = "com.burakgon.aiusage"
    static let oldDirectory = "~/Library/Application Support/AI Usage/"
    private static let keys: Set<String> = [
        "trackedProviderIDs.v1", "menuBarVisibleProviders.v3", "menuBarMetricSelections.v3",
        "providerOrder.v1", "menuBarConfigured.v3", "initialSettingsCompleted.v1",
        "openUsageProvidersAdded.v1", "zaiProviderAdded.v1", "kiroProviderAdded.v1",
        "commandCodeProviderAdded.v1", "tokenHarborProviderAdded.v1", "geminiProviderAdded.v1",
        "geminiOrderNormalized.v1", "seededProvidersRestored.v1", "usageDisplayMode",
        "refreshInterval", "appLanguage.v1", "cloudSync.installationID", "cloudSync.lastRole",
        "cloudSync.service", "cloudSync.privateInstance"
    ]

    @MainActor
    static func offerIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: completed) else { return }
        guard let old = defaults.persistentDomain(forName: oldDomain),
              keys.contains(where: { old[$0] != nil }) else {
            defaults.set(true, forKey: completed)
            return
        }
        let prompt = NSAlert()
        prompt.messageText = cloudText("Bring your settings into AI Bell?", "将旧版设置导入 AI Bell？")
        prompt.informativeText = cloudText(
            "Copy preferences, private server settings and saved cloud and Gemini sessions from the previous app on this Mac. Quit the old app first to avoid duplicate reports. Original files will be kept.",
            "从这台 Mac 的旧版应用复制偏好设置、私有云配置以及已保存的云同步与 Gemini 登录。请先退出旧版，避免重复上报。原文件会保留。"
        )
        prompt.addButton(withTitle: cloudText("Import", "导入"))
        prompt.addButton(withTitle: cloudText("Start fresh", "全新开始"))
        NSApp.activate()
        if prompt.runModal() == .alertFirstButtonReturn {
            do {
                try transfer(old, to: defaults, files: LocalTextFileAccessor())
            } catch {
                let alert = NSAlert()
                alert.messageText = cloudText("Some settings could not be imported.", "部分设置未能导入。")
                alert.informativeText = cloudText("Restart AI Bell to retry.", "重新打开 AI Bell 可以重试。")
                alert.runModal()
                return
            }
        }
        defaults.set(true, forKey: completed)
    }

    static func transfer(_ old: [String: Any], to defaults: UserDefaults, files: TextFileAccessing) throws {
        let gemini = oldDirectory + "gemini-auth.json"
        if !files.exists(GeminiAuthStore.sessionPath), files.exists(gemini) {
            let data = Data(try files.readText(gemini).utf8)
            if let saved = try? JSONDecoder().decode(GeminiSavedSession.self, from: data),
               GeminiCookieNormalizer.hasGoogleSessionCookies(saved.cookieHeader) {
                try files.writeText(GeminiAuthStore.sessionPath, String(decoding: data, as: UTF8.self))
            }
        }
        let tokens = oldDirectory + "cloud-sync-tokens.json"
        if defaults.object(forKey: "cloudSync.connection") == nil, files.exists(tokens),
           let data = old["cloudSync.connection"] as? Data,
           let connection = try? JSONDecoder().decode(CloudSyncConnection.self, from: data),
           (try? CloudSyncClient.origin(from: connection.origin.absoluteString)) != nil {
            let map = try JSONDecoder().decode([String: String].self, from: Data(files.readText(tokens).utf8))
            if let token = map[connection.keychainAccount], !token.isEmpty {
                try CloudSyncKeychain.save(token, connection: connection, files: files, deleteLegacyKeychain: { _ in })
                defaults.set(data, forKey: "cloudSync.connection")
            }
        }
        for key in keys where defaults.object(forKey: key) == nil {
            if let value = old[key] { defaults.set(value, forKey: key) }
        }
    }
}
