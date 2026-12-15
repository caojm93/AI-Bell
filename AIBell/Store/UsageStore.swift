import Foundation
import Observation

struct MenuBarReading: Equatable, Sendable {
    let provider: ProviderID
    let metric: MenuBarMetricID
    let value: MenuBarReadingValue
    let displayMode: UsageDisplayMode
    let isStale: Bool
    /// The session runs out before its reset at its current pace.
    let isAtRisk: Bool

    init(
        provider: ProviderID,
        metric: MenuBarMetricID,
        value: MenuBarReadingValue,
        displayMode: UsageDisplayMode,
        isStale: Bool,
        isAtRisk: Bool = false
    ) {
        self.provider = provider
        self.metric = metric
        self.value = value
        self.displayMode = displayMode
        self.isStale = isStale
        self.isAtRisk = isAtRisk
    }
}

struct MenuBarProviderReadings: Equatable, Identifiable, Sendable {
    let provider: ProviderID
    let selectedMetrics: [MenuBarMetricID]
    let readings: [MenuBarReading]

    var id: ProviderID { provider }
    var showsMetricLabels: Bool { readings.count > 1 }
}

@MainActor
@Observable
final class UsageStore {
    private(set) var states: [ProviderID: ProviderState]
    private(set) var installedProviderIDs: Set<ProviderID>?
    private(set) var trackedProviderIDs: Set<ProviderID>
    private(set) var lastAttemptAt: Date?
    private(set) var lastSuccessfulRefreshAt: Date?
    private(set) var refreshInterval: RefreshIntervalOption

    private(set) var attemptedAtByProvider: [ProviderID: Date] = [:]
    @ObservationIgnored var onUsageChange: (() -> Void)?
    @ObservationIgnored private var localCollectionEnabled = true

    private let providers: [any UsageProvider]
    private let availabilityChecker: any ProviderAvailabilityChecking
    private let providerTimeout: Duration
    private let periodicTransientRetryDelay: Duration
    private let transientRecoveryDelay: Duration

    private struct ProviderRefresh {
        let id: UUID
        let work: Task<Void, Never>
        var deadline: Task<Void, Never>?
    }

    private var providerRefreshes: [ProviderID: ProviderRefresh] = [:]
    private var cadenceTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var recoveryPendingProviders: Set<ProviderID> = []
    private var recoveryAttemptedProviders: Set<ProviderID> = []
    private var refreshGeneration = 0

    init(
        providers: [any UsageProvider] = [
            ClaudeProvider(),
            CodexProvider(),
            CursorProvider(),
            AntigravityProvider(),
            GeminiProvider(),
            CopilotProvider(),
            DevinProvider(),
            GrokProvider(),
            KiroProvider(),
            ZAIProvider(),
            CommandCodeProvider(),
            TokenHarborProvider()
        ],
        availabilityChecker: any ProviderAvailabilityChecking =
            SystemProviderAvailabilityChecker(),
        refreshInterval: RefreshIntervalOption = .fiveMinutes,
        trackedProviderIDs: Set<ProviderID> = Set(ProviderID.allCases),
        providerTimeout: Duration = .seconds(60),
        periodicTransientRetryDelay: Duration = .seconds(5),
        transientRecoveryDelay: Duration = .seconds(30)
    ) {
        self.providers = providers
        self.availabilityChecker = availabilityChecker
        self.refreshInterval = refreshInterval
        self.trackedProviderIDs = trackedProviderIDs
        self.providerTimeout = providerTimeout
        self.periodicTransientRetryDelay = periodicTransientRetryDelay
        self.transientRecoveryDelay = transientRecoveryDelay
        states = Dictionary(uniqueKeysWithValues: ProviderID.allCases.map {
            ($0, ProviderState(provider: $0))
        })
    }

    func start() {
        guard localCollectionEnabled, cadenceTask == nil else { return }
        LoginShellEnvironment.shared.prewarm()
        cadenceTask = makeCadenceTask(
            refreshImmediately: true,
            initialTrigger: "app_start"
        )
    }

    func stop() {
        cadenceTask?.cancel()
        cadenceTask = nil
        cancelTransientRecovery(resetAttempted: true)
        cancelRefresh()
    }

    func setLocalCollectionEnabled(_ enabled: Bool) {
        guard localCollectionEnabled != enabled else { return }
        localCollectionEnabled = enabled
        if enabled {
            start()
        } else {
            stop()
        }
    }

    func setTrackedProviders(_ providers: Set<ProviderID>) {
        guard trackedProviderIDs != providers else { return }

        let newlyEnabled = providers.subtracting(trackedProviderIDs)
        trackedProviderIDs = providers
        for provider in ProviderID.allCases where !providers.contains(provider) {
            states[provider]?.isRefreshing = false
        }

        onUsageChange?()
        guard cadenceTask != nil else { return }
        cadenceTask?.cancel()
        cadenceTask = nil
        cancelRefresh()
        cadenceTask = makeCadenceTask(
            refreshImmediately: !newlyEnabled.isEmpty,
            initialProviderIDs: newlyEnabled.isEmpty ? nil : newlyEnabled,
            initialTrigger: "provider_enabled"
        )
    }

    func setRefreshInterval(_ interval: RefreshIntervalOption) {
        guard refreshInterval != interval else { return }
        refreshInterval = interval

        guard cadenceTask != nil else { return }
        cadenceTask?.cancel()
        cadenceTask = makeCadenceTask(refreshImmediately: false)
    }

    func refreshNow() {
        guard localCollectionEnabled else { return }
        cadenceTask?.cancel()
        cadenceTask = nil
        cancelTransientRecovery(resetAttempted: true)
        cancelRefresh()
        cadenceTask = makeCadenceTask(
            refreshImmediately: true,
            initialTrigger: "manual_refresh"
        )
    }

    func refresh(
        providerIDs requestedProviderIDs: Set<ProviderID>? = nil,
        trigger: String = "manual_or_direct"
    ) async {
        guard localCollectionEnabled else { return }
        if let refreshTask {
            await refreshTask.value
            return
        }

        refreshGeneration += 1
        let generation = refreshGeneration
        let providers = self.providers
        let trackedProviderIDs = self.trackedProviderIDs
        let availabilityChecker = self.availabilityChecker
        let task = Task { [weak self] in
            let installedProviders =
                await availabilityChecker.installedProviders()
            guard !Task.isCancelled else { return }

            self?.applyInstalledProviders(installedProviders)

            let requested = requestedProviderIDs ?? trackedProviderIDs
            let effectiveProviders = providers.filter { provider in
                trackedProviderIDs.contains(provider.id) &&
                    requested.contains(provider.id) &&
                    (installedProviders?.contains(provider.id) ?? true)
            }

            guard let self else { return }
            let deadlines = effectiveProviders.compactMap {
                self.startProviderRefresh($0, trigger: trigger)
            }
            if effectiveProviders.isEmpty {
                self.lastAttemptAt = Date()
                self.onUsageChange?()
            }
            for deadline in deadlines {
                await deadline.value
            }
        }
        refreshTask = task
        await task.value
        if generation == refreshGeneration {
            refreshTask = nil
        }
    }

    func isProviderVisibleInDashboard(_ provider: ProviderID) -> Bool {
        trackedProviderIDs.contains(provider) &&
            states[provider]?.isToolInstalled != false
    }

    func availableMenuBarItems(
        for provider: ProviderID
    ) -> [MenuBarItemID] {
        guard trackedProviderIDs.contains(provider),
              states[provider]?.isToolInstalled != false else {
            return []
        }
        return states[provider]?.snapshot?.availableMenuBarItems ?? []
    }

    var availableMenuBarItemsByProvider:
        [ProviderID: [MenuBarItemID]] {
        Dictionary(uniqueKeysWithValues: ProviderID.allCases.map {
            ($0, availableMenuBarItems(for: $0))
        })
    }

    func isMenuBarItemAvailable(_ item: MenuBarItemID) -> Bool {
        availableMenuBarItems(for: item.provider).contains(item)
    }

    func menuBarReadings(
        for items: [MenuBarItemID],
        displayMode: UsageDisplayMode = .used
    ) -> [MenuBarReading] {
        let now = Date()
        return items.compactMap { item in
            guard trackedProviderIDs.contains(item.provider),
                  let state = states[item.provider],
                  state.isToolInstalled != false,
                  let value = state.snapshot?.menuBarValue(
                    for: item.metric,
                    displayMode: displayMode
                  ) else {
                return nil
            }

            return MenuBarReading(
                provider: item.provider,
                metric: item.metric,
                value: value,
                displayMode: displayMode,
                isStale: state.isStale,
                isAtRisk: state.snapshot?.isAtRisk(item.metric, now: now) ?? false
            )
        }
    }

    func menuBarProviderReadings(
        for configurations: [MenuBarProviderConfiguration],
        displayMode: UsageDisplayMode = .used
    ) -> [MenuBarProviderReadings] {
        configurations.compactMap { configuration in
            guard trackedProviderIDs.contains(configuration.provider),
                  let state = states[configuration.provider],
                  state.isToolInstalled != false else {
                return nil
            }

            let items = configuration.metrics.map {
                MenuBarItemID(
                    provider: configuration.provider,
                    metric: $0
                )
            }
            var readings = menuBarReadings(
                for: items,
                displayMode: displayMode
            )
            // Selected metrics can vanish from the live snapshot (for
            // example, Claude accounts without a five-hour window return
            // `five_hour: null`). Show the provider's default metric rather
            // than nothing, without touching the saved selection.
            if readings.isEmpty,
               let fallback = AppPreferences.defaultMenuBarItem(
                   for: configuration.provider,
                   in: availableMenuBarItems(for: configuration.provider)
               ) {
                readings = menuBarReadings(
                    for: [fallback],
                    displayMode: displayMode
                )
            }
            return MenuBarProviderReadings(
                provider: configuration.provider,
                selectedMetrics: configuration.metrics,
                readings: readings
            )
        }
    }

    func menuBarReading(
        for item: MenuBarItemID,
        displayMode: UsageDisplayMode = .used
    ) -> MenuBarReading? {
        menuBarReadings(for: [item], displayMode: displayMode).first
    }

    private func applyInstalledProviders(_ installedProviders: Set<ProviderID>?) {
        installedProviderIDs = installedProviders
        guard let installedProviders else { return }

        for provider in ProviderID.allCases {
            states[provider]?.isToolInstalled =
                installedProviders.contains(provider)
            if !installedProviders.contains(provider) {
                states[provider]?.isRefreshing = false
            }
        }
    }

    private func startProviderRefresh(
        _ provider: any UsageProvider,
        trigger: String
    ) -> Task<Void, Never>? {
        guard providerRefreshes[provider.id] == nil else { return nil }

        let id = UUID()
        let providerID = provider.id
        let shouldRetryTransient = trigger == "periodic_timer" &&
            states[providerID]?.snapshot != nil &&
            periodicTransientRetryDelay >= .zero
        let retryDelay = periodicTransientRetryDelay
        states[providerID]?.isRefreshing = true

        // File and Keychain calls can block after cancellation. Keep the worker
        // separate from the deadline and never start another until it returns.
        let work = Task.detached(priority: .utility) { [weak self] in
            let fetchOnce: @Sendable () async -> Result<ProviderSnapshot, ProviderFailure> = {
                await KeychainPromptScope.$trigger.withValue(trigger) {
                    await KeychainPromptScope.$provider.withValue(providerID.rawValue) {
                        do {
                            return Result<ProviderSnapshot, ProviderFailure>.success(try await provider.fetch())
                        } catch let failure as ProviderFailure {
                            return .failure(failure)
                        } catch {
                            return .failure(ProviderFailure(
                                .transient, "\(providerID.displayName) could not be refreshed."
                            ))
                        }
                    }
                }
            }

            var result = await fetchOnce()
            // Absorb brief background proxy/network blips quietly before
            // surfacing a stale warning locally and to remote sync viewers.
            if shouldRetryTransient,
               case .failure(let failure) = result,
               failure.kind == .transient,
               !Task.isCancelled {
                do {
                    try await Task.sleep(for: retryDelay)
                    if !Task.isCancelled {
                        result = await fetchOnce()
                    }
                } catch {
                    // Cancelled while waiting to retry.
                }
            }
            await self?.completeProviderRefresh(providerID, id: id, result: result)
        }
        let deadline = Task { [weak self, providerTimeout] in
            do {
                try await Task.sleep(for: providerTimeout)
            } catch {
                return
            }
            self?.expireProviderRefresh(providerID, id: id)
        }

        providerRefreshes[providerID] = ProviderRefresh(id: id, work: work, deadline: deadline)
        return deadline
    }

    private func completeProviderRefresh(
        _ provider: ProviderID,
        id: UUID,
        result: Result<ProviderSnapshot, ProviderFailure>
    ) {
        guard let attempt = providerRefreshes[provider], attempt.id == id else { return }
        providerRefreshes[provider] = nil
        guard let deadline = attempt.deadline else { return }
        deadline.cancel()
        applyFetchResult(result, for: provider)
    }

    private func expireProviderRefresh(_ provider: ProviderID, id: UUID) {
        guard let attempt = providerRefreshes[provider], attempt.id == id, attempt.deadline != nil else { return }
        providerRefreshes[provider]?.deadline = nil
        attempt.work.cancel()
        applyFetchResult(.failure(ProviderFailure(.transient, "Refresh timed out. Try again.")), for: provider)
    }

    private func applyFetchResult(
        _ result: Result<ProviderSnapshot, ProviderFailure>,
        for provider: ProviderID
    ) {
        guard trackedProviderIDs.contains(provider), var state = states[provider] else { return }
        let completedAt = Date()
        lastAttemptAt = completedAt
        state.isRefreshing = false
        switch result {
        case .success(let snapshot):
            state.snapshot = snapshot
            state.failure = nil
            lastSuccessfulRefreshAt = max(lastSuccessfulRefreshAt ?? snapshot.fetchedAt, snapshot.fetchedAt)
            recoveryAttemptedProviders.remove(provider)
            recoveryPendingProviders.remove(provider)
        case .failure(let failure):
            if !failure.preservesLastGood {
                state.snapshot = nil
            }
            state.failure = failure
            if failure.kind == .transient,
               cadenceTask != nil,
               refreshInterval.duration > transientRecoveryDelay,
               !recoveryAttemptedProviders.contains(provider) {
                recoveryPendingProviders.insert(provider)
                scheduleTransientRecoveryIfNeeded()
            } else {
                recoveryPendingProviders.remove(provider)
            }
        }
        states[provider] = state
        attemptedAtByProvider[provider] = completedAt
        onUsageChange?()
    }

    private func scheduleTransientRecoveryIfNeeded() {
        guard recoveryTask == nil,
              !recoveryPendingProviders.isEmpty,
              localCollectionEnabled,
              cadenceTask != nil else {
            return
        }
        let delay = transientRecoveryDelay
        recoveryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.recoveryTask = nil
            guard self.localCollectionEnabled, self.cadenceTask != nil else {
                self.recoveryPendingProviders.removeAll()
                return
            }
            let targets = self.recoveryPendingProviders.filter { provider in
                self.trackedProviderIDs.contains(provider) &&
                    self.states[provider]?.failure?.kind == .transient
            }
            self.recoveryPendingProviders.removeAll()
            guard !targets.isEmpty else { return }
            self.recoveryAttemptedProviders.formUnion(targets)
            await self.refresh(providerIDs: targets, trigger: "transient_recovery")
        }
    }

    private func cancelTransientRecovery(resetAttempted: Bool) {
        recoveryTask?.cancel()
        recoveryTask = nil
        recoveryPendingProviders.removeAll()
        if resetAttempted {
            recoveryAttemptedProviders.removeAll()
        }
    }

    private func cancelRefresh() {
        refreshGeneration += 1
        refreshTask?.cancel()
        refreshTask = nil
        for provider in Array(providerRefreshes.keys) {
            guard let attempt = providerRefreshes[provider], let deadline = attempt.deadline else { continue }
            providerRefreshes[provider]?.deadline = nil
            deadline.cancel()
            attempt.work.cancel()
            states[provider]?.isRefreshing = false
        }
    }

    private func makeCadenceTask(
        refreshImmediately: Bool,
        initialProviderIDs: Set<ProviderID>? = nil,
        initialTrigger: String = "app_start"
    ) -> Task<Void, Never> {
        let duration = refreshInterval.duration
        return Task { [weak self, duration] in
            if refreshImmediately {
                await self?.refresh(
                    providerIDs: initialProviderIDs,
                    trigger: initialTrigger
                )
            }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: duration)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                await self?.refresh(trigger: "periodic_timer")
            }
        }
    }
}
