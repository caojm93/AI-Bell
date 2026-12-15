import AppKit
import SwiftUI

struct DashboardView: View {
    @Environment(\.appLanguage) private var appLanguage
    @Bindable var store: UsageStore
    @Bindable var launchAtLogin: LaunchAtLoginController
    @Binding var usageDisplayMode: UsageDisplayMode
    @Binding var refreshInterval: RefreshIntervalOption
    let availableUpdateVersion: String?
    let isCheckingForUpdates: Bool
    var checkForUpdates: @MainActor () -> Void = {}
    var openSettings: @MainActor () -> Void = {}
    var openCloudSync: @MainActor () -> Void = {}
    var providerOrder: [ProviderID] = ProviderID.allCases
    var now: Date? = nil
    var maxPanelHeight: CGFloat? = nil
    var cloudSync: CloudSyncController? = nil

    var body: some View {
        let _ = appLanguage
        DashboardContentView(
            store: store,
            usageDisplayMode: $usageDisplayMode,
            providerOrder: providerOrder,
            now: now,
            maxPanelHeight: maxPanelHeight,
            cloudSync: cloudSync,
            openCloudSync: openCloudSync
        )
        .safeAreaBar(edge: .bottom, spacing: 0) {
            footer
        }
        .frame(width: 392)
        .usagePanelStyle()
        .onAppear {
            store.setRefreshInterval(refreshInterval)
            store.start()
        }
        .onChange(of: refreshInterval) { _, interval in
            store.setRefreshInterval(interval)
        }
    }

    private var footer: some View {
        let hasStaleReadings = hasStaleReadings
        let updated = displayedRefreshDate
        let freshness: (symbol: String, tint: Color) = if hasStaleReadings {
            ("exclamationmark.triangle.fill", UsagePalette.warning)
        } else if updated != nil {
            ("checkmark.circle.fill", UsagePalette.accent)
        } else {
            ("clock", UsagePalette.muted)
        }
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: freshness.symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(freshness.tint)

                Group {
                    if let updated {
                        HStack(spacing: 3) {
                            Text(L10n.tr(hasStaleReadings ? "Last updated" : "Updated"))
                            Text(updated, style: .relative)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityHint(hasStaleReadings ? L10n.tr("Some readings are out of date.") : "")
                    } else if cloudSync?.usesRemoteSource == true || store.lastAttemptAt != nil {
                        Text(L10n.tr("Not updated"))
                    } else {
                        Text(L10n.tr("Waiting to refresh"))
                    }
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(UsagePalette.muted)
            .lineLimit(1)

            Spacer()

            if let version = availableUpdateVersion {
                Button(action: checkForUpdates) {
                    Label(L10n.tr("Update"), systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(UsageButtonStyle(.primary))
                .disabled(isCheckingForUpdates)
                .help(L10n.format("Update AI Bell to %@", version))
            }

            HStack(spacing: 5) {
                Button {
                    if cloudSync?.usesRemoteSource == true {
                        cloudSync?.requestSync()
                    } else {
                        store.refreshNow()
                    }
                } label: {
                    RefreshButtonLabel(isRefreshing: isRefreshing)
                }
                .help(L10n.tr(isRefreshing ? "Refreshing usage" : "Refresh now"))
                .disabled(isRefreshing)

                Button(action: openSettings) {
                    SettingsButtonLabel()
                }
                .help(L10n.tr("Settings"))
                .accessibilityLabel(L10n.tr("Settings"))
                .accessibilityHint(L10n.tr("Shows settings in the menu bar panel"))
            }
            .buttonStyle(UsageButtonStyle(.icon))
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .usageCard(cornerRadius: 16)
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 7)
    }

    private var displayedRefreshDate: Date? {
        if let cloudSync, cloudSync.usesRemoteSource {
            return cloudSync.selectedDevice?.providers.compactMap(\.fetchedAt).max()
        }
        return store.lastSuccessfulRefreshAt
    }

    private var hasStaleReadings: Bool {
        if let cloudSync, cloudSync.usesRemoteSource {
            guard let device = cloudSync.selectedDevice else { return false }
            let readingTime = now ?? Date()
            return providerOrder.contains { device.state(for: $0, now: readingTime)?.isStale == true }
        }
        return store.states.values.contains { $0.isStale && store.isProviderVisibleInDashboard($0.provider) }
    }

    private var isRefreshing: Bool {
        if cloudSync?.usesRemoteSource == true { return cloudSync?.isSyncing == true }
        return store.states.values.contains(where: \.isRefreshing)
    }
}

struct SettingsButtonLabel: View {
    var body: some View {
        Image(systemName: "gearshape")
            .frame(width: RefreshButtonLabel.size, height: RefreshButtonLabel.size)
    }
}

struct RefreshButtonLabel: View {
    static let size: CGFloat = 28

    let isRefreshing: Bool

    var body: some View {
        ZStack {
            if isRefreshing {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityLabel(L10n.tr(isRefreshing ? "Refreshing usage" : "Refresh now"))
    }
}

struct DashboardContentView: View {
    @Environment(\.appLanguage) private var appLanguage
    @Bindable var store: UsageStore
    @Binding var usageDisplayMode: UsageDisplayMode
    var providerOrder: [ProviderID] = ProviderID.allCases
    var now: Date? = nil
    var maxPanelHeight: CGFloat? = nil
    var cloudSync: CloudSyncController? = nil
    var openCloudSync: @MainActor () -> Void = {}

    @State private var measuredRowsHeight: CGFloat = 0

    var body: some View {
        let _ = appLanguage
        VStack(spacing: 8) {
            header
            providerRows
        }
        .padding([.horizontal, .top], 10)
        .padding(.bottom, 6)
    }

    private var maxRowsHeight: CGFloat? {
        guard let maxPanelHeight else { return nil }
        return max(360, maxPanelHeight - 110)
    }

    @ViewBuilder
    private var providerRows: some View {
        if let maxRowsHeight, measuredRowsHeight > maxRowsHeight {
            ScrollView {
                measuredProviderRows
            }
            .frame(height: maxRowsHeight)
            .scrollIndicators(.hidden)
        } else {
            measuredProviderRows
        }
    }

    private var measuredProviderRows: some View {
        providerRowsContent
            .onGeometryChange(for: CGFloat.self) { proxy in
                ceil(proxy.size.height)
            } action: { height in
                if abs(measuredRowsHeight - height) > 0.5 {
                    measuredRowsHeight = height
                }
            }
    }

    private var providerRowsContent: some View {
        VStack(spacing: 8) {
            if cloudSync?.usesRemoteSource == true && visibleProviders.isEmpty {
                ContentUnavailableView(
                    L10n.tr("No remote readings yet"),
                    systemImage: "desktopcomputer",
                    description: Text(cloudSync?.errorMessage ?? cloudText("Choose “Sync and view usage” on the Mac that shares its readings.", "请在提供数据的 Mac 上选择“同步并查看用量”并登录同一账号。"))
                )
                .frame(maxWidth: .infinity)
            }
            ForEach(visibleProviders) { provider in
                if let state = displayedState(for: provider) {
                    ProviderSectionView(
                        state: state,
                        isLocal: cloudSync?.usesRemoteSource != true,
                        displayMode: usageDisplayMode,
                        now: now
                    )
                }
            }
        }
    }

    private var visibleProviders: [ProviderID] {
        if cloudSync?.usesRemoteSource == true {
            return providerOrder.filter { displayedState(for: $0) != nil }
        }
        return providerOrder.filter(store.isProviderVisibleInDashboard)
    }

    private func displayedState(for provider: ProviderID) -> ProviderState? {
        if let cloudSync, cloudSync.usesRemoteSource {
            return cloudSync.selectedDevice?.state(for: provider, now: now ?? Date())
        }
        return store.states[provider]
    }

    private func headerLabel(_ title: String, systemImage: String, primary: Bool = false) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: primary ? 13 : 11, weight: .semibold))
            .lineLimit(1)
    }

    private var header: some View {
        HStack(alignment: .center) {
            HStack(spacing: 5) {
                Image(systemName: "bell.badge.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(UsagePalette.warning, UsagePalette.accent)
                    .accessibilityHidden(true)
                Text(L10n.tr("AI Bell"))
            }
            .font(.headline.weight(.semibold))
            .fixedSize()

            Spacer()

            if let cloudSync, let role = cloudSync.connection?.role {
                let sourceTitle = cloudSync.usesRemoteSource
                    ? cloudSync.selectedDevice?.name ?? L10n.tr("Remote Mac")
                    : L10n.tr("This Mac")
                Menu {
                    if role == .hybrid {
                        Button(L10n.tr("This Mac")) { cloudSync.source = nil }
                    } else {
                        Button(L10n.tr("Default Mac")) { cloudSync.source = nil }
                    }
                    ForEach(cloudSync.remoteDevices) { device in
                        Button(device.name) { cloudSync.source = device.id }
                    }
                } label: {
                    HStack(spacing: 4) {
                        headerLabel(
                            sourceTitle,
                            systemImage: cloudSync.usesRemoteSource ? "desktopcomputer" : "laptopcomputer"
                        )
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(UsageButtonStyle(.compact))
                .frame(maxWidth: 124)
                .fixedSize(horizontal: true, vertical: false)
                .help(sourceTitle)
                .accessibilityLabel(L10n.tr("Usage data source"))
                .accessibilityValue(sourceTitle)
            }

            if let cloudSync {
                let signedOut = cloudSync.connection == nil
                Button(action: openCloudSync) {
                    headerLabel(
                        L10n.tr(signedOut ? "Sign in / Register" : "Mobile"),
                        systemImage: "iphone", primary: signedOut
                    )
                    .fixedSize()
                }
                .buttonStyle(UsageButtonStyle(signedOut ? .primary : .compact))
                .help(L10n.tr("Check your quota on your phone"))
            }

            Text(AppVersion.displayText)
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(UsagePalette.muted)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(UsagePalette.surfaceSoft, in: Capsule())
                .help(AppVersion.detailedText)
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 28)
    }
}
