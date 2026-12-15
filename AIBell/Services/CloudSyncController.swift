import Foundation
import Observation
import UserNotifications

struct DashboardPollSchedule {
    private(set) var next = Date.distantPast
    private var interval: TimeInterval = 60

    mutating func received(at start: Date, changed: Bool) {
        interval = changed ? 60 : min(300, interval * 2)
        next = start.addingTimeInterval(interval)
    }
}

@MainActor
@Observable
final class CloudSyncController {
    let privateCloud: PrivateCloudManager
    private(set) var connection: CloudSyncConnection?
    private(set) var dashboard: CloudSyncDashboard?
    private(set) var lastSyncAt: Date?
    private(set) var isAuthenticating = false
    private(set) var isSyncing = false
    private(set) var isChangingRole = false
    private(set) var roleError: String?
    private(set) var isSigningOut = false
    private(set) var errorMessage: String?
    private(set) var nativeNotifications = false
    var source: String? {
        didSet {
            if let connection {
                defaults.set(source, forKey: sourceKey(connection))
            }
        }
    }

    var remoteDevices: [CloudSyncDevice] {
        dashboard?.devices.filter { $0.role.sharesUsage && $0.id != connection?.id && $0.signedOutAt == nil } ?? []
    }

    var usesRemoteSource: Bool {
        connection?.role == .viewer || (connection?.role == .hybrid && source != nil)
    }

    var selectedDevice: CloudSyncDevice? {
        guard usesRemoteSource else { return nil }
        if let source, let selected = remoteDevices.first(where: { $0.id == source }) {
            return selected
        }
        if connection?.role == .viewer {
            return remoteDevices.first(where: { $0.id == dashboard?.monitorDeviceId }) ?? remoteDevices.first
        }
        return nil
    }

    @ObservationIgnored private let store: UsageStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let client = CloudSyncClient()
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var tokenRead: Task<String, Error>?
    @ObservationIgnored private var cadenceTask: Task<Void, Never>?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var syncAgain = false
    @ObservationIgnored private var manualPending = false
    @ObservationIgnored private var poll = DashboardPollSchedule()
    @ObservationIgnored private var lastReportAt: Date?
    @ObservationIgnored private var lastSamples: [CloudSyncSample] = []
    @ObservationIgnored private var etag: String?
    private static let connectionKey = "cloudSync.connection"
    private static let installationKey = "cloudSync.installationID"
    private static let serviceKey = "cloudSync.service"

    var preferredRole: CloudSyncRole {
        connection?.role ?? defaults.string(forKey: "cloudSync.lastRole").flatMap(CloudSyncRole.init(rawValue:)) ?? .hybrid
    }

    var serviceAddress: String {
        connection?.origin.absoluteString ??
            defaults.string(forKey: Self.serviceKey) ?? CloudSyncClient.defaultServer
    }

    init(store: UsageStore, defaults: UserDefaults) {
        self.store = store
        privateCloud = PrivateCloudManager(defaults: defaults)
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.connectionKey),
           let connection = try? JSONDecoder().decode(CloudSyncConnection.self, from: data) {
            self.connection = connection
            source = defaults.string(forKey: sourceKey(connection))
            nativeNotifications = defaults.object(forKey: notificationKey(connection)) != nil
            store.setLocalCollectionEnabled(connection.role.sharesUsage)
        }
        store.onUsageChange = { [weak self] in
            guard let self, self.connection?.role != .viewer else { return }
            self.enqueueSync(manual: false)
        }
    }

    func start() {
        guard connection != nil, cadenceTask == nil else { return }
        cadenceTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.enqueueSync(manual: false)
                do {
                    // Align the next tick with a poll scheduled by a provider callback.
                    let remaining = self?.poll.next.timeIntervalSinceNow ?? 0
                    try await Task.sleep(for: .seconds(remaining > 0 ? min(60, remaining) : 60))
                } catch {
                    return
                }
            }
        }
    }

    func stop() {
        cadenceTask?.cancel()
        cadenceTask = nil
        syncTask?.cancel()
        syncAgain = false
        manualPending = false
        poll = DashboardPollSchedule()
    }

    func authenticate(
        server: String, account: String, password: String, role: CloudSyncRole, name: String, registering: Bool, setup: String? = nil
    ) async {
        guard connection == nil, !isAuthenticating else { return }
        isAuthenticating = true
        errorMessage = nil
        defer { isAuthenticating = false }
        do {
            let origin = try CloudSyncClient.origin(from: server)
            let cleanedName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
            let deviceName = cleanedName.isEmpty ? "Mac" : cleanedName
            let result = try await client.authorize(
                origin: origin, account: account, password: password, name: deviceName,
                role: role, installationID: installationID, registering: registering, setup: setup
            )
            let connection = result.connection
            do {
                try CloudSyncKeychain.save(result.token, connection: connection)
            } catch {
                try? await client.signOut(connection: connection, token: result.token, installationID: installationID)
                throw error
            }
            defaults.set(connection.role.rawValue, forKey: "cloudSync.lastRole")
            defaults.set(origin.absoluteString, forKey: Self.serviceKey)
            defaults.set(try JSONEncoder().encode(connection), forKey: Self.connectionKey)
            self.connection = connection
            source = defaults.string(forKey: sourceKey(connection))
            nativeNotifications = defaults.object(forKey: notificationKey(connection)) != nil
            token = result.token
            store.setLocalCollectionEnabled(connection.role.sharesUsage)
            start()
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    func changeRole(to role: CloudSyncRole) async {
        guard let current = connection, role != current.role, !isChangingRole, !isSigningOut else { return }
        isChangingRole = true
        roleError = nil
        stop()
        defer {
            isChangingRole = false
            start()
        }
        await syncTask?.value
        guard connection == current else { return }
        do {
            let updated = CloudSyncConnection(origin: current.origin, id: current.id, name: current.name,
                                              role: role, account: current.account)
            let encoded = try JSONEncoder().encode(updated)
            let key = try await deviceToken(for: current)
            try await client.changeRole(role, connection: current, token: key)
            guard connection == current else { return }
            defaults.set(encoded, forKey: Self.connectionKey)
            defaults.set(role.rawValue, forKey: "cloudSync.lastRole")
            connection = updated
            source = nil
            etag = nil
            lastReportAt = nil
            lastSamples = []
            store.setLocalCollectionEnabled(role.sharesUsage)
        } catch CloudSyncError.status(let code) where [401, 404, 405].contains(code) {
            roleError = cloudText("Could not change mode. Check device access or update your self-hosted server.",
                                  "切换失败，请检查设备授权。自建服务器请先升级至 v2 或更高版本。")
        } catch {
            roleError = error.localizedDescription
        }
    }

    func signOut() async {
        guard let connection, !isSigningOut, !isChangingRole else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        do {
            let key = try await deviceToken(for: connection)
            try await client.signOut(connection: connection, token: key, installationID: installationID)
            clearConnection(connection)
        } catch CloudSyncError.status(401) {
            clearConnection(connection)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestSync() {
        enqueueSync(manual: true)
    }

    private func enqueueSync(manual: Bool) {
        guard connection != nil, !isSigningOut, !isChangingRole else { return }
        manualPending = manualPending || manual
        if syncTask != nil {
            syncAgain = true
            return
        }
        syncTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.syncAgain = false
                let force = self.manualPending
                self.manualPending = false
                await self.sync(manual: force)
            } while self.syncAgain && !Task.isCancelled
            self.syncTask = nil
            if self.syncAgain { self.enqueueSync(manual: false) }
        }
    }

    func setNativeNotifications(_ enabled: Bool) async {
        guard let connection else { return }
        if enabled {
            let authorized = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])) == true
            guard self.connection == connection else { return }
            guard authorized else {
                errorMessage = L10n.tr("Allow AI Bell notifications in System Settings.")
                return
            }
            defaults.set(Date(), forKey: notificationKey(connection))
        } else {
            defaults.removeObject(forKey: notificationKey(connection))
        }
        nativeNotifications = enabled
    }

    func menuBarGroups(
        preferences: AppPreferences, now: Date
    ) -> [MenuBarProviderReadings] {
        guard let selectedDevice else { return [] }
        let groups = preferences.menuBarProviderConfigurations
            .filter { selectedDevice.state(for: $0.provider, now: now)?.snapshot?.availableMenuBarItems.isEmpty == false }
        let configurations = groups.isEmpty
            ? preferences.providerOrder.compactMap { provider -> MenuBarProviderConfiguration? in
                guard let items = selectedDevice.state(for: provider, now: now)?.snapshot?.availableMenuBarItems,
                      let item = AppPreferences.defaultMenuBarItem(for: provider, in: items) else { return nil }
                return MenuBarProviderConfiguration(provider: provider, metrics: [item.metric])
            }
            : groups

        return configurations.compactMap { configuration in
            guard let state = selectedDevice.state(for: configuration.provider, now: now),
                  let snapshot = state.snapshot else { return nil }
            let mode = preferences.usageDisplayMode
            var metrics = configuration.metrics.filter { snapshot.menuBarValue(for: $0, displayMode: mode) != nil }
            if metrics.isEmpty, let fallback = AppPreferences.defaultMenuBarItem(
                for: configuration.provider, in: snapshot.availableMenuBarItems
            ) {
                metrics = [fallback.metric]
            }
            let readings = metrics.compactMap { metric in
                snapshot.menuBarValue(for: metric, displayMode: mode).map { value in
                    MenuBarReading(
                        provider: configuration.provider, metric: metric, value: value,
                        displayMode: mode, isStale: state.isStale,
                        isAtRisk: !state.isStale && snapshot.isAtRisk(metric, now: now)
                    )
                }
            }
            return MenuBarProviderReadings(
                provider: configuration.provider, selectedMetrics: configuration.metrics, readings: readings
            )
        }
    }

    private func sync(manual: Bool) async {
        guard let connection, !isSigningOut else { return }
        let start = Date()
        // Provider completions can arrive many times per minute. Only a real
        // change or a due heartbeat should bypass the dashboard schedule.
        if !manual, start < poll.next {
            guard connection.role.sharesUsage, store.lastAttemptAt != nil,
                  needsReport(reportSamples(for: connection, now: start), at: start) else { return }
        }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let token = try await deviceToken(for: connection)
            try Task.checkCancellation()
            guard self.connection == connection, !isSigningOut else { return }
            self.token = token
            // The report is a full replacement. Preserve the previous cloud
            // snapshots while this launch's first provider refreshes finish.
            let preload = dashboard == nil && connection.role.sharesUsage
            if preload {
                try await loadDashboard(connection: connection, token: token)
            }
            var reported = false
            let currentTime = Date()
            if connection.role.sharesUsage, store.lastAttemptAt != nil {
                let samples = reportSamples(for: connection, now: currentTime)
                if needsReport(samples, at: currentTime) {
                    try await client.report(samples, at: currentTime, connection: connection, token: token)
                    try Task.checkCancellation()
                    guard self.connection == connection else { return }
                    reported = true
                    lastReportAt = currentTime
                    lastSamples = samples
                }
            }
            if !preload || reported {
                try await loadDashboard(connection: connection, token: token, forceFast: manual)
            }
            lastSyncAt = Date()
            errorMessage = nil
            if let dashboard {
                await notify(dashboard, connection: connection)
            }
        } catch CloudSyncError.status(401) {
            if !Task.isCancelled, self.connection == connection {
                clearConnection(connection)
                errorMessage = L10n.tr("This Mac’s cloud access was revoked.")
            }
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    private func deviceToken(for connection: CloudSyncConnection) async throws -> String {
        if let token { return token }
        if let tokenRead { return try await tokenRead.value }

        // A new app signature can make macOS request Keychain approval.
        let read = Task.detached(priority: .utility) {
            try CloudSyncKeychain.read(connection)
        }
        tokenRead = read
        defer { tokenRead = nil }
        return try await read.value
    }

    private func needsReport(_ samples: [CloudSyncSample], at now: Date) -> Bool {
        guard let lastReportAt, now.timeIntervalSince(lastReportAt) < 600,
              samples.count == lastSamples.count else { return true }
        return zip(samples, lastSamples).contains { $0.materiallyDiffers(from: $1) }
    }

    private func reportSamples(for connection: CloudSyncConnection, now: Date) -> [CloudSyncSample] {
        let previous = dashboard?.devices.first { $0.id == connection.id }
        return ProviderID.allCases.compactMap { provider in
            guard store.isProviderVisibleInDashboard(provider), var state = store.states[provider] else { return nil }
            let saved = previous?.providers.first { $0.provider == provider.rawValue }
            guard let attemptedAt = store.attemptedAtByProvider[provider] else { return saved }
            if state.snapshot == nil, state.failure?.preservesLastGood == true {
                state.snapshot = previous?.state(for: provider, now: now)?.snapshot
            }
            return CloudSyncSample(state: state, attemptedAt: attemptedAt)
        }
    }

    private func loadDashboard(connection: CloudSyncConnection, token: String, forceFast: Bool = false) async throws {
        let start = Date()
        let (latest, etag) = try await client.dashboard(connection: connection, token: token, etag: etag)
        try Task.checkCancellation()
        guard self.connection == connection else { throw CancellationError() }
        poll.received(at: start, changed: forceFast || latest != nil)
        if let latest {
            dashboard = latest
            // A removed, signed-out or now view-only source must not strand
            // the dashboard. Hybrid returns to this Mac, viewer to the default.
            if let source, !remoteDevices.contains(where: { $0.id == source }) {
                self.source = nil
            }
        }
        self.etag = etag
    }

    private func notify(_ dashboard: CloudSyncDashboard, connection: CloudSyncConnection) async {
        guard let enabledAt = defaults.object(forKey: notificationKey(connection)) as? Date else { return }
        let cursor = "cloudSync.alertCursor.\(connection.keychainAccount)"
        let last = defaults.integer(forKey: cursor)
        let now = Date()
        for alert in dashboard.alerts.reversed() where alert.id > last && alert.createdAt >= enabledAt {
            guard self.connection == connection, nativeNotifications, !Task.isCancelled else { return }
            guard alert.canNotify(at: now, rules: dashboard.rules) else {
                defaults.set(alert.id, forKey: cursor)
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.detail
            content.sound = .default
            do {
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "cloud-alert-\(connection.id)-\(alert.id)", content: content, trigger: nil)
                )
                defaults.set(alert.id, forKey: cursor)
            } catch {
                return
            }
        }
    }

    func removedPrivateService(_ address: String) {
        if let connection, connection.origin.absoluteString == address { clearConnection(connection) }
        if defaults.string(forKey: Self.serviceKey) == address { defaults.removeObject(forKey: Self.serviceKey) }
    }

    private func clearConnection(_ connection: CloudSyncConnection) {
        roleError = nil
        stop()
        defer { store.setLocalCollectionEnabled(true) }
        defaults.set(connection.role.rawValue, forKey: "cloudSync.lastRole")
        defaults.set(connection.origin.absoluteString, forKey: Self.serviceKey)
        defaults.removeObject(forKey: Self.connectionKey)
        self.connection = nil
        source = nil
        token = nil
        dashboard = nil
        etag = nil
        lastSyncAt = nil
        lastSamples = []
        lastReportAt = nil
        nativeNotifications = false
        errorMessage = nil
        do {
            try CloudSyncKeychain.remove(connection)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var installationID: String {
        if let id = defaults.string(forKey: Self.installationKey) { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: Self.installationKey)
        return id
    }

    private func sourceKey(_ connection: CloudSyncConnection) -> String {
        "cloudSync.source.\(connection.keychainAccount)"
    }

    private func notificationKey(_ connection: CloudSyncConnection) -> String {
        "cloudSync.notifications.\(connection.keychainAccount)"
    }
}
