import XCTest
@testable import AIBell

@MainActor
final class UsageStoreTests: XCTestCase {
    func testRestoredSyncRolesControlLocalRefreshAndSource() async throws {
        for storedRole in ["hybrid", "viewer", "collector"] {
            let suite = "SyncRole.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(Data("""
                {"origin":"https://example.test","id":"local","name":"Mac","account":"test","role":"\(storedRole)"}
                """.utf8), forKey: "cloudSync.connection")
            let provider = CountingProvider(id: .codex, result: .success(snapshot(provider: .codex, session: 10, weekly: 20)))
            let store = UsageStore(providers: [provider], availabilityChecker: FixedProviderAvailabilityChecker(installed: [.codex]))
            let sync = CloudSyncController(store: store, defaults: defaults)
            let viewer = storedRole == "viewer"
            XCTAssertEqual(sync.connection?.role, viewer ? .viewer : .hybrid)
            XCTAssertEqual(sync.usesRemoteSource, viewer)
            sync.source = "another-mac"
            XCTAssertTrue(sync.usesRemoteSource)
            // Looking at another device must not suspend hybrid collection.
            // Don't start network sync in this isolated store test.
            store.onUsageChange = nil
            await store.refresh()
            let count = await provider.fetchCallCount()
            XCTAssertEqual(count, viewer ? 0 : 1)
            XCTAssertEqual(store.lastAttemptAt == nil, viewer)
            sync.source = nil
            XCTAssertEqual(sync.usesRemoteSource, viewer)
        }
        XCTAssertThrowsError(try JSONDecoder().decode(CloudSyncRole.self, from: Data(#""unknown""#.utf8)))
    }

    func testDashboardPollingBacksOffUntilDataChanges() {
        var schedule = DashboardPollSchedule()
        var now = Date(timeIntervalSince1970: 1000)
        XCTAssertLessThan(schedule.next, now)
        for (changed, seconds) in [(true, 60), (false, 120), (false, 240), (false, 300), (false, 300), (true, 60)] {
            schedule.received(at: now, changed: changed)
            now.addTimeInterval(TimeInterval(seconds))
            XCTAssertEqual(schedule.next, now)
        }
    }

    func testStalledProviderDoesNotBlockOtherResultsOrFutureRefreshes() async {
        let antigravity = CountingProvider(
            id: .antigravity, result: .success(snapshot(provider: .antigravity, session: 20, weekly: 35))
        )
        let gemini = StalledProvider(snapshot: snapshot(provider: .gemini, session: 30, weekly: 40))
        let store = UsageStore(
            providers: [antigravity, gemini],
            availabilityChecker: FixedProviderAvailabilityChecker(installed: [.antigravity, .gemini]),
            providerTimeout: .milliseconds(200)
        )
        var publishedWhileGeminiWasRefreshing = false
        store.onUsageChange = {
            if store.states[.antigravity]?.snapshot != nil, store.states[.gemini]?.isRefreshing == true {
                publishedWhileGeminiWasRefreshing = true
            }
        }
        let fallback = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            await gemini.release()
        }
        defer {
            fallback.cancel()
            store.onUsageChange = nil
        }

        await store.refresh()
        XCTAssertTrue(publishedWhileGeminiWasRefreshing)
        XCTAssertEqual(store.states[.gemini]?.failure?.kind, .transient)
        XCTAssertFalse(store.states[.gemini]?.isRefreshing ?? true)
        XCTAssertNil(store.states[.gemini]?.snapshot)

        await store.refresh()
        let healthyFetches = await antigravity.fetchCallCount()
        let stalledFetches = await gemini.calls
        XCTAssertEqual(healthyFetches, 2)
        XCTAssertEqual(stalledFetches, 1)
        await gemini.release()
    }

    func testTransientFailureRetainsLastGoodAndMarksMetricStale() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = ProviderSnapshot(
            provider: .claude,
            planName: "Pro",
            windows: [QuotaWindow(kind: .session, usedPercent: 72, resetsAt: nil)],
            fetchedAt: now
        )
        let claude = SequencedProvider(
            id: .claude,
            results: [
                .success(snapshot),
                .failure(ProviderFailure(.transient, "Offline"))
            ]
        )
        let store = UsageStore(
            providers: [claude],
            availabilityChecker: FixedProviderAvailabilityChecker(
                installed: [.claude]
            )
        )
        let item = MenuBarItemID(provider: .claude, metric: .session)

        await store.refresh()
        await store.refresh()

        XCTAssertEqual(store.states[.claude]?.snapshot, snapshot)
        XCTAssertTrue(store.states[.claude]?.isStale == true)
        XCTAssertEqual(
            store.menuBarReading(for: item),
            MenuBarReading(
                provider: .claude,
                metric: .session,
                value: .percentage(72),
                displayMode: .used,
                isStale: true
            )
        )
    }

    func testMenuBarReadingCarriesRiskFromSnapshot() async {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func store(used: Double) -> UsageStore {
            let snapshot = ProviderSnapshot(
                provider: .claude,
                planName: "Pro",
                windows: [QuotaWindow(
                    kind: .session,
                    usedPercent: used,
                    resetsAt: t0.addingTimeInterval(5 * 3_600),
                    startsAt: t0
                )],
                fetchedAt: t0.addingTimeInterval(3_600)
            )
            return UsageStore(
                providers: [SequencedProvider(id: .claude, results: [.success(snapshot)])],
                availabilityChecker: FixedProviderAvailabilityChecker(installed: [.claude])
            )
        }
        let item = MenuBarItemID(provider: .claude, metric: .session)

        let fast = store(used: 40)
        await fast.refresh()
        XCTAssertEqual(fast.menuBarReading(for: item)?.isAtRisk, true)

        let slow = store(used: 10)
        await slow.refresh()
        XCTAssertEqual(slow.menuBarReading(for: item)?.isAtRisk, false)
    }

    func testAuthenticationFailureClearsLastGoodAndHidesUnavailableMetric() async {
        let snapshot = ProviderSnapshot(
            provider: .codex,
            planName: nil,
            windows: [QuotaWindow(kind: .session, usedPercent: 18, resetsAt: nil)],
            fetchedAt: Date()
        )
        let codex = SequencedProvider(
            id: .codex,
            results: [
                .success(snapshot),
                .failure(ProviderFailure(.authentication, "Logged out"))
            ]
        )
        let store = UsageStore(
            providers: [codex],
            availabilityChecker: FixedProviderAvailabilityChecker(
                installed: [.codex]
            )
        )
        let item = MenuBarItemID(provider: .codex, metric: .session)

        await store.refresh()
        await store.refresh()

        XCTAssertNil(store.states[.codex]?.snapshot)
        XCTAssertNil(store.menuBarReading(for: item))
        XCTAssertEqual(store.availableMenuBarItems(for: .codex), [])
    }

    func testMenuBarReadingsUseExactMetricsInUserOrder() async {
        let claude = SequencedProvider(
            id: .claude,
            results: [.success(snapshot(
                provider: .claude,
                session: 20,
                weekly: 35
            ))]
        )
        let codex = SequencedProvider(
            id: .codex,
            results: [.success(snapshot(
                provider: .codex,
                session: 81,
                weekly: 42
            ))]
        )
        let store = UsageStore(
            providers: [claude, codex],
            availabilityChecker: FixedProviderAvailabilityChecker()
        )
        let items = [
            MenuBarItemID(provider: .codex, metric: .weekly),
            MenuBarItemID(provider: .claude, metric: .session),
            MenuBarItemID(provider: .claude, metric: .weekly)
        ]

        await store.refresh()

        let readings = store.menuBarReadings(for: items)
        XCTAssertEqual(readings.map(\.provider), [.codex, .claude, .claude])
        XCTAssertEqual(readings.map(\.metric), [.weekly, .session, .weekly])
        XCTAssertEqual(
            readings.map(\.value),
            [.percentage(42), .percentage(20), .percentage(35)]
        )

        let groups = store.menuBarProviderReadings(
            for: [
                MenuBarProviderConfiguration(
                    provider: .codex,
                    metrics: [.weekly]
                ),
                MenuBarProviderConfiguration(
                    provider: .claude,
                    metrics: [.session, .weekly]
                )
            ]
        )
        XCTAssertEqual(groups.map(\.provider), [.codex, .claude])
        XCTAssertEqual(groups[0].readings.map(\.metric), [.weekly])
        XCTAssertEqual(
            groups[1].readings.map(\.metric),
            [.session, .weekly]
        )
    }

    func testProviderGroupFallsBackToDefaultMetricWhenSelectionIsMissing() async {
        // Some Claude accounts have no five-hour window: the API returns
        // `five_hour: null`, so a saved "session" selection yields nothing.
        let claude = SequencedProvider(
            id: .claude,
            results: [.success(ProviderSnapshot(
                provider: .claude,
                planName: "Max",
                windows: [
                    QuotaWindow(kind: .weekly, usedPercent: 1, resetsAt: nil),
                    QuotaWindow(kind: .fable, usedPercent: 0, resetsAt: nil)
                ],
                fetchedAt: Date()
            ))]
        )
        let store = UsageStore(
            providers: [claude],
            availabilityChecker: FixedProviderAvailabilityChecker(
                installed: [.claude]
            )
        )

        await store.refresh()

        let groups = store.menuBarProviderReadings(
            for: [MenuBarProviderConfiguration(
                provider: .claude,
                metrics: [.session]
            )]
        )
        XCTAssertEqual(groups.map(\.provider), [.claude])
        XCTAssertEqual(groups[0].readings.map(\.metric), [.weekly])
        XCTAssertEqual(groups[0].readings.map(\.value), [.percentage(1)])
    }

    func testExplicitWeeklyMetricNeverFallsBackToSession() async {
        let codex = SequencedProvider(
            id: .codex,
            results: [.success(ProviderSnapshot(
                provider: .codex,
                planName: "Pro",
                windows: [
                    QuotaWindow(
                        kind: .session,
                        usedPercent: 17,
                        resetsAt: nil
                    )
                ],
                fetchedAt: Date()
            ))]
        )
        let store = UsageStore(
            providers: [codex],
            availabilityChecker: FixedProviderAvailabilityChecker(
                installed: [.codex]
            )
        )
        let weekly = MenuBarItemID(provider: .codex, metric: .weekly)

        await store.refresh()

        XCTAssertNil(store.menuBarReading(for: weekly))
        XCTAssertFalse(store.isMenuBarItemAvailable(weekly))
    }

    func testAvailableMetricsComeOnlyFromTheLiveSnapshot() async {
        let snapshot = ProviderSnapshot(
            provider: .codex,
            planName: "Pro",
            windows: [
                QuotaWindow(
                    kind: .weekly,
                    usedPercent: 37,
                    resetsAt: nil
                ),
                QuotaWindow(
                    kind: .sparkSession,
                    usedPercent: 14,
                    resetsAt: nil
                ),
                QuotaWindow(
                    kind: .sparkWeekly,
                    usedPercent: 48,
                    resetsAt: nil
                )
            ],
            billingUsage: .flexCreditBalance(
                remainingCredits: 120,
                usdValue: 4.8
            ),
            fetchedAt: Date()
        )
        let store = UsageStore(
            providers: [
                SequencedProvider(id: .codex, results: [.success(snapshot)])
            ],
            availabilityChecker: FixedProviderAvailabilityChecker(
                installed: [.codex]
            )
        )

        await store.refresh()

        XCTAssertEqual(
            store.availableMenuBarItems(for: .codex),
            [
                MenuBarItemID(provider: .codex, metric: .weekly),
                MenuBarItemID(provider: .codex, metric: .spark),
                MenuBarItemID(provider: .codex, metric: .sparkWeekly),
                MenuBarItemID(provider: .codex, metric: .credits)
            ]
        )
        XCTAssertFalse(store.isMenuBarItemAvailable(
            MenuBarItemID(provider: .codex, metric: .session)
        ))
        XCTAssertEqual(
            store.menuBarReading(
                for: MenuBarItemID(provider: .codex, metric: .credits)
            )?.value,
            .credits(remaining: 120, usdValue: 4.8)
        )
    }

    func testMissingToolIsNeitherFetchedNorShown() async {
        let claude = CountingProvider(
            id: .claude,
            result: .success(snapshot(
                provider: .claude,
                session: 20,
                weekly: 35
            ))
        )
        let codex = CountingProvider(
            id: .codex,
            result: .success(snapshot(
                provider: .codex,
                session: 81,
                weekly: 42
            ))
        )
        let store = UsageStore(
            providers: [claude, codex],
            availabilityChecker: FixedProviderAvailabilityChecker(
                installed: [.claude]
            )
        )

        await store.refresh()
        let claudeFetches = await claude.fetchCallCount()
        let codexFetches = await codex.fetchCallCount()

        XCTAssertEqual(claudeFetches, 1)
        XCTAssertEqual(codexFetches, 0)
        XCTAssertTrue(store.isProviderVisibleInDashboard(.claude))
        XCTAssertFalse(store.isProviderVisibleInDashboard(.codex))
        XCTAssertEqual(
            store.menuBarReadings(for: [
                MenuBarItemID(provider: .claude, metric: .session),
                MenuBarItemID(provider: .codex, metric: .session)
            ]).map(\.provider),
            [.claude]
        )
        XCTAssertEqual(
            store.menuBarProviderReadings(
                for: [
                    MenuBarProviderConfiguration(
                        provider: .claude,
                        metrics: [.session]
                    ),
                    MenuBarProviderConfiguration(
                        provider: .codex,
                        metrics: [.session]
                    )
                ]
            ).map(\.provider),
            [.claude]
        )
    }

    func testWeeklyDefaultsRenderOnlyInstalledProviders() async {
        let installCombinations: [Set<ProviderID>] = [
            [],
            [.claude],
            [.codex],
            [.claude, .codex]
        ]

        for installedProviders in installCombinations {
            let claude = CountingProvider(
                id: .claude,
                result: .success(snapshot(
                    provider: .claude,
                    session: 20,
                    weekly: 35
                ))
            )
            let codex = CountingProvider(
                id: .codex,
                result: .success(snapshot(
                    provider: .codex,
                    session: 81,
                    weekly: 42
                ))
            )
            let store = UsageStore(
                providers: [claude, codex],
                availabilityChecker: FixedProviderAvailabilityChecker(
                    installed: installedProviders
                )
            )

            await store.refresh()

            let suiteName =
                "UsageStoreTests.installation.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let preferences = AppPreferences(defaults: defaults)
            preferences.configureDefaultMenuBarProviders(
                availableItemsByProvider:
                    store.availableMenuBarItemsByProvider
            )

            XCTAssertEqual(
                preferences.selectedMenuBarMetrics(for: .claude),
                [.weekly]
            )
            XCTAssertEqual(
                preferences.selectedMenuBarMetrics(for: .codex),
                [.weekly]
            )
            XCTAssertEqual(
                store.menuBarProviderReadings(
                    for: preferences.menuBarProviderConfigurations
                ).map(\.provider),
                ProviderID.allCases.filter(installedProviders.contains)
            )
            for provider in ProviderID.allCases {
                XCTAssertEqual(
                    store.isProviderVisibleInDashboard(provider),
                    installedProviders.contains(provider)
                )
            }
            let claudeFetches = await claude.fetchCallCount()
            let codexFetches = await codex.fetchCallCount()
            XCTAssertEqual(
                claudeFetches,
                installedProviders.contains(.claude) ? 1 : 0
            )
            XCTAssertEqual(
                codexFetches,
                installedProviders.contains(.codex) ? 1 : 0
            )

            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    func testUntrackedProviderIsNeitherFetchedNorShown() async {
        let claude = CountingProvider(
            id: .claude,
            result: .success(snapshot(
                provider: .claude,
                session: 20,
                weekly: 35
            ))
        )
        let codex = CountingProvider(
            id: .codex,
            result: .success(snapshot(
                provider: .codex,
                session: 81,
                weekly: 42
            ))
        )
        let store = UsageStore(
            providers: [claude, codex],
            availabilityChecker: FixedProviderAvailabilityChecker(),
            trackedProviderIDs: [.claude]
        )

        await store.refresh()
        let claudeFetches = await claude.fetchCallCount()
        let codexFetches = await codex.fetchCallCount()

        XCTAssertEqual(claudeFetches, 1)
        XCTAssertEqual(codexFetches, 0)
        XCTAssertTrue(store.isProviderVisibleInDashboard(.claude))
        XCTAssertFalse(store.isProviderVisibleInDashboard(.codex))
    }

    func testEnablingTrackingRefreshesOnlyTheNewProvider() async {
        let claude = CountingProvider(
            id: .claude,
            result: .success(snapshot(
                provider: .claude,
                session: 20,
                weekly: 35
            ))
        )
        let codex = CountingProvider(
            id: .codex,
            result: .success(snapshot(
                provider: .codex,
                session: 81,
                weekly: 42
            ))
        )
        let store = UsageStore(
            providers: [claude, codex],
            availabilityChecker: FixedProviderAvailabilityChecker(),
            trackedProviderIDs: [.claude]
        )
        store.start()
        await store.refresh()

        store.setTrackedProviders([.claude, .codex])
        await Task.yield()
        await store.refresh(providerIDs: [.codex])

        let claudeFetches = await claude.fetchCallCount()
        let codexFetches = await codex.fetchCallCount()
        XCTAssertEqual(claudeFetches, 1)
        XCTAssertEqual(codexFetches, 1)
        store.stop()
    }

    func testInstalledButLoggedOutProviderRemainsVisible() async {
        let store = UsageStore(
            providers: [
                SequencedProvider(
                    id: .claude,
                    results: [.failure(ProviderFailure(
                        .authentication,
                        "Not logged in. Run `claude` to authenticate."
                    ))]
                )
            ],
            availabilityChecker: FixedProviderAvailabilityChecker(
                installed: [.claude]
            )
        )

        await store.refresh()

        XCTAssertTrue(store.isProviderVisibleInDashboard(.claude))
        XCTAssertEqual(
            store.states[.claude]?.failure?.kind,
            .authentication
        )
        XCTAssertEqual(
            store.menuBarProviderReadings(
                for: [
                    MenuBarProviderConfiguration(
                        provider: .claude,
                        metrics: [.session]
                    )
                ]
            ),
            [
                MenuBarProviderReadings(
                    provider: .claude,
                    selectedMetrics: [.session],
                    readings: []
                )
            ]
        )
    }

    func testRefreshIntervalCanBeChangedWithoutRecreatingTheStore() {
        let store = UsageStore(
            providers: [],
            availabilityChecker: FixedProviderAvailabilityChecker()
        )

        XCTAssertEqual(store.refreshInterval, .fiveMinutes)

        store.setRefreshInterval(.thirtyMinutes)

        XCTAssertEqual(store.refreshInterval, .thirtyMinutes)
    }

    func testRemainingUsageIsBoundedToARealPercentage() {
        XCTAssertEqual(
            UsageDisplayMode.remaining.displayedPercent(from: 62),
            38
        )
        XCTAssertEqual(
            UsageDisplayMode.remaining.displayedPercent(from: 140),
            0
        )
        XCTAssertEqual(
            UsageDisplayMode.remaining.displayedPercent(from: -10),
            100
        )
    }

    func testRemainingUsageIsTheFirstAndDefaultDisplayOption() {
        XCTAssertEqual(UsageDisplayMode.defaultSelection, .remaining)
        XCTAssertEqual(UsageDisplayMode.allCases, [.remaining, .used])
    }

    func testPeriodicTransientBlipRetriesQuietlyWithoutSurfacingFailure() async {
        let initial = snapshot(provider: .antigravity, session: 10, weekly: 80)
        let updated = snapshot(provider: .antigravity, session: 15, weekly: 82)
        let provider = SequencedProvider(
            id: .antigravity,
            results: [
                .success(initial),
                .failure(ProviderFailure(.transient, "Proxy reset")),
                .success(updated)
            ]
        )
        let store = UsageStore(
            providers: [provider],
            availabilityChecker: FixedProviderAvailabilityChecker(installed: [.antigravity]),
            periodicTransientRetryDelay: .milliseconds(20)
        )
        var sawStaleFailure = false
        store.onUsageChange = {
            if store.states[.antigravity]?.failure != nil {
                sawStaleFailure = true
            }
        }
        defer { store.onUsageChange = nil }

        await store.refresh(trigger: "app_start")
        XCTAssertEqual(store.states[.antigravity]?.snapshot, initial)

        await store.refresh(trigger: "periodic_timer")
        XCTAssertFalse(sawStaleFailure)
        XCTAssertEqual(store.states[.antigravity]?.snapshot, updated)
        XCTAssertNil(store.states[.antigravity]?.failure)
    }

    func testPeriodicAuthenticationFailureDoesNotRetryQuietly() async {
        let initial = snapshot(provider: .codex, session: 20, weekly: 40)
        let recovered = snapshot(provider: .codex, session: 25, weekly: 41)
        let provider = SequencedProvider(
            id: .codex,
            results: [
                .success(initial),
                .failure(ProviderFailure(.authentication, "Token expired")),
                .success(recovered)
            ]
        )
        let store = UsageStore(
            providers: [provider],
            availabilityChecker: FixedProviderAvailabilityChecker(installed: [.codex]),
            periodicTransientRetryDelay: .milliseconds(10)
        )

        await store.refresh(trigger: "app_start")
        await store.refresh(trigger: "periodic_timer")

        XCTAssertEqual(store.states[.codex]?.failure?.kind, .authentication)
        XCTAssertNil(store.states[.codex]?.snapshot)
    }

    func testTransientFailureTriggersSingleFastRecoveryWhenCadenceActive() async {
        let initial = snapshot(provider: .codex, session: 20, weekly: 40)
        let recovered = snapshot(provider: .codex, session: 28, weekly: 44)
        let provider = SequencedProvider(
            id: .codex,
            results: [
                .success(initial),
                .failure(ProviderFailure(.transient, "Blip 1")),
                .failure(ProviderFailure(.transient, "Blip 2")),
                .success(recovered)
            ]
        )
        let store = UsageStore(
            providers: [provider],
            availabilityChecker: FixedProviderAvailabilityChecker(installed: [.codex]),
            refreshInterval: .fiveMinutes,
            periodicTransientRetryDelay: .milliseconds(10),
            transientRecoveryDelay: .milliseconds(60)
        )
        store.start()
        defer { store.stop() }

        // Wait for initial app_start refresh to complete.
        for _ in 0..<40 where store.states[.codex]?.snapshot == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.states[.codex]?.snapshot, initial)

        // Periodic refresh hits two consecutive transient failures -> surfaces stale
        // state, then schedules fast recovery after 60ms.
        await store.refresh(trigger: "periodic_timer")
        XCTAssertEqual(store.states[.codex]?.failure?.kind, .transient)

        for _ in 0..<50 where store.states[.codex]?.failure != nil {
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertEqual(store.states[.codex]?.snapshot, recovered)
        XCTAssertNil(store.states[.codex]?.failure)
    }

    func testURLSessionHTTPClientRetriesTransientTransportErrorOnFreshSession() async throws {
        let url = URL(string: "https://example.com/usage")!
        let attempts = HTTPClientAttemptRecorder()
        let client = URLSessionHTTPClient(
            retryDelays: [.milliseconds(10), .milliseconds(10)]
        ) { request, session in
            let count = attempts.record(session: session)
            if count == 1 {
                throw URLError(.networkConnectionLost)
            }
            if count == 2 {
                let badGateway = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 502,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data(), badGateway)
            }
            let ok = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["X-Test": "ok"]
            )!
            return (Data("ok".utf8), ok)
        }

        let response = try await client.send(HTTPRequest(method: .get, url: url))
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(response.header("x-test"), "ok")
        XCTAssertEqual(attempts.count, 3)
        XCTAssertEqual(attempts.uniqueSessionCount, 3)
    }

    func testURLSessionHTTPClientSkipsRetryWhenDisallowed() async {
        let url = URL(string: "https://example.com/oauth/token")!
        let attempts = HTTPClientAttemptRecorder()
        let client = URLSessionHTTPClient(
            retryDelays: [.milliseconds(10), .milliseconds(10)]
        ) { _, session in
            _ = attempts.record(session: session)
            throw URLError(.timedOut)
        }

        do {
            _ = try await client.send(HTTPRequest(
                method: .post,
                url: url,
                allowsTransientRetry: false
            ))
            XCTFail("Expected URLError.timedOut to be thrown")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(attempts.count, 1)
    }

    private func snapshot(
        provider: ProviderID,
        session: Double,
        weekly: Double
    ) -> ProviderSnapshot {
        ProviderSnapshot(
            provider: provider,
            planName: nil,
            windows: [
                QuotaWindow(
                    kind: .session,
                    usedPercent: session,
                    resetsAt: nil
                ),
                QuotaWindow(
                    kind: .weekly,
                    usedPercent: weekly,
                    resetsAt: nil
                )
            ],
            fetchedAt: Date()
        )
    }
}

private actor StalledProvider: UsageProvider {
    nonisolated let id: ProviderID = .gemini
    private let snapshot: ProviderSnapshot
    private var continuation: CheckedContinuation<ProviderSnapshot, Never>?
    private(set) var calls = 0
    private var released = false

    init(snapshot: ProviderSnapshot) {
        self.snapshot = snapshot
    }

    func fetch() async throws -> ProviderSnapshot {
        calls += 1
        if released { return snapshot }
        return await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        released = true
        continuation?.resume(returning: snapshot)
        continuation = nil
    }
}

private final class HTTPClientAttemptRecorder: @unchecked Sendable {
    private let lock = NSLock()
    // Retain sessions for the test's lifetime so freed addresses cannot be
    // reused by the allocator when checking unique session identity.
    private var sessions: [URLSession] = []

    func record(session: URLSession) -> Int {
        lock.withLock {
            sessions.append(session)
            return sessions.count
        }
    }

    var count: Int {
        lock.withLock { sessions.count }
    }

    var uniqueSessionCount: Int {
        lock.withLock { Set(sessions.map(ObjectIdentifier.init)).count }
    }
}
