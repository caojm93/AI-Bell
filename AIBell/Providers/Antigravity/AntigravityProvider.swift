import Foundation

actor AntigravityProvider: UsageProvider {
    nonisolated let id = ProviderID.antigravity

    private let localClient: AntigravityLocalClient
    private let runner: ProcessRunning
    private let locateCLI: @Sendable () -> String?
    private let dateProvider: DateProviding

    init(
        localClient: AntigravityLocalClient = AntigravityLocalClient(),
        runner: ProcessRunning = SystemProcessRunner(),
        locateCLI: @escaping @Sendable () -> String? = { AntigravityCLI.executable() },
        dateProvider: DateProviding = SystemDateProvider()
    ) {
        self.localClient = localClient
        self.runner = runner
        self.locateCLI = locateCLI
        self.dateProvider = dateProvider
    }

    func fetch() async throws -> ProviderSnapshot {
        if let data = await localClient.summary(),
           let snapshot = AntigravityUsageMapper.summary(
               [data], planName: nil, now: dateProvider.now()
           ), !snapshot.windows.isEmpty {
            return snapshot
        }

        try Task.checkCancellation()
        guard let executable = locateCLI() else {
            throw ProviderFailure(.transient, "Open Antigravity or install the Antigravity CLI to refresh quota.")
        }
        // The CLI owns authentication. Never surface its raw output in the UI or sync logs.
        guard let result = try? runner.run(
            executable: executable,
            arguments: ["usage", "--json"],
            environment: [:],
            timeout: 15
        ), result.succeeded,
           let snapshot = AntigravityUsageMapper.cliSummary(
               Data(result.stdout.utf8), now: dateProvider.now()
           ), !snapshot.windows.isEmpty else {
            throw ProviderFailure(.transient, "Quota unavailable. Open Antigravity or check `agy usage` in Terminal.")
        }
        return snapshot
    }
}

enum AntigravityCLI {
    static let guideURL = URL(string: "https://antigravity.google/docs/cli/getting-started")!

    static func executable() -> String? {
        let paths = [
            LoginShellEnvironment.shared.value(for: "PATH") ?? "",
            ProcessInfo.processInfo.environment["PATH"] ?? "",
            "~/.local/bin:/opt/homebrew/bin:/usr/local/bin"
        ]
        return executable(searchPath: paths.joined(separator: ":"))
    }

    static func executable(searchPath: String) -> String? {
        for entry in searchPath.split(separator: ":") {
            let path = expandHome(String(entry))
            guard path.hasPrefix("/") else { continue }
            let candidate = URL(fileURLWithPath: path).appendingPathComponent("agy").path
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate, isDirectory: &isDirectory),
               !isDirectory.boolValue, FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}
