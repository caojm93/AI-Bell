import AppKit
import SwiftUI
import XCTest
@testable import AIBell

/// Off-screen renders. No screen recording, live credentials or personal readings.
@MainActor
final class ReadmeShowcaseTests: XCTestCase {
    func testRenderReadmeShowcase() async throws {
        guard let path = ProcessInfo.processInfo.environment["AIBELL_SHOWCASE_DIR"] else {
            throw XCTSkip("Run scripts/render_readme_images.sh to regenerate the README.")
        }
        let dir = URL(fileURLWithPath: path)
        let icon = try XCTUnwrap(NSImage(contentsOf: dir.appendingPathComponent("app-icon.png")))
        let now = Date()
        let providers = [Sample(.claude, "Max", 38, 88, now), Sample(.codex, "Pro", 13, 43, now),
                         Sample(.gemini, "Google AI Pro", 26, 22, now)]
        let ids = Set(providers.map(\.id))
        let store = UsageStore(providers: providers, availabilityChecker: FixedProviderAvailabilityChecker(installed: ids),
                               trackedProviderIDs: ids)
        await store.refresh()
        defer { store.stop() }
        for language in [AppLanguage.simplifiedChinese, .english] {
            try L10n.withLanguage(language) {
                let zh = language == .simplifiedChinese
                let suffix = zh ? "zh" : "en"
                let hero = Hero(icon: icon, store: store, now: now, zh: zh)
                try render(hero.environment(\.appLanguage, language).environment(\.locale, language.resolvedLocale),
                           to: dir.appendingPathComponent("overview-\(suffix).png"))
                let samples = [CloudSyncAlert(id: 1, deviceName: "Mac mini", provider: "claude", type: "high",
                                              usedPercent: 88, createdAt: now, cycle: now + 259200),
                               CloudSyncAlert(id: 2, deviceName: "Mac mini", provider: "gemini", type: "low24",
                                              usedPercent: 22, createdAt: now, cycle: now + 36000)]
                let alerts = HStack(spacing: 22) {
                    ForEach(samples) { alert in
                        AlertExample(icon: icon, alert: alert, zh: zh)
                    }
                }.padding(30).background(Color(red: 0.91, green: 0.94, blue: 1))
                try render(alerts, to: dir.appendingPathComponent("alerts-\(suffix).png"))
            }
        }
    }

    private func render(_ content: some View, to url: URL) throws {
        let dark = url.lastPathComponent.hasPrefix("overview")
        let view = NSHostingView(rootView: content.environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
    }
}

private struct Hero: View {
    let icon: NSImage
    let store: UsageStore
    let now: Date
    let zh: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.035, green: 0.065, blue: 0.19), Color(red: 0.075, green: 0.18, blue: 0.53)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.blue.opacity(0.85), .clear], center: UnitPoint(x: 0.8, y: 0.6),
                           startRadius: 75, endRadius: 530)
            ForEach(0..<6, id: \.self) { index in
                Circle().stroke(.white.opacity(0.12), lineWidth: 1)
                    .frame(width: CGFloat(480 + index * 98), height: CGFloat(480 + index * 98)).position(x: 811, y: 290)
            }
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Image(nsImage: icon).resizable().frame(width: 102, height: 102)
                        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 25, style: .continuous).stroke(.white.opacity(0.25)))
                    Text("AI Bell").font(.system(size: 87, weight: .bold, design: .rounded))
                        .kerning(-3).padding(.top, 18)
                    Text(zh ? "AI 额度提醒，常驻菜单栏。" : "AI quota alerts in your menu bar.")
                        .font(.system(size: zh ? 28 : 25, weight: .medium))
                        .padding(.top, 6)
                    HStack(spacing: 12) {
                        ForEach(["macOS", "Android", "Web"], id: \.self) { name in
                            Text(name).font(.system(size: 16, weight: .medium))
                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .background(.white.opacity(0.10), in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.2)))
                        }
                    }.padding(.top, 38)
                }.foregroundStyle(.white)
                Spacer()
                DashboardContentView(store: store, usageDisplayMode: .constant(.remaining),
                                     providerOrder: [.claude, .codex, .gemini], now: now)
                    .foregroundStyle(.white)
                    .frame(width: 392)
                    .padding(4)
                    .background(Color(red: 0.075, green: 0.105, blue: 0.19), in: RoundedRectangle(cornerRadius: 26))
                    .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.30)))
                    .shadow(color: .black.opacity(0.2), radius: 22, y: 12)
            }.padding(.leading, 82).padding(.trailing, 88)
        }.frame(width: 1100, height: 568).clipped()
    }
}

private struct AlertExample: View {
    let icon: NSImage
    let alert: CloudSyncAlert
    let zh: Bool

    var body: some View {
        let high = alert.type == "high"
        let tint = high ? Color(red: 0.86, green: 0.32, blue: 0.08) : Color(red: 0.10, green: 0.31, blue: 0.83)
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                Image(nsImage: icon).resizable().frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                Text("AI Bell").font(.system(size: 17, weight: .semibold))
                Spacer()
                Text(zh ? "现在" : "now").font(.system(size: 15)).foregroundStyle(.secondary)
            }
            Text(alert.title).font(.system(size: 25, weight: .bold))
            HStack(alignment: .firstTextBaseline) {
                Text(alert.detail + (zh ? " 已用" : " used")).font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Text(high ? (zh ? "3 天后重置" : "Resets in 3d") : (zh ? "10 小时后重置" : "Resets in 10h"))
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(tint)
            }
            Capsule().fill(tint.opacity(0.12)).frame(height: 10).overlay(alignment: .leading) {
                Capsule().fill(tint).frame(width: 453 * (alert.usedPercent ?? 0) / 100)
            }
        }.frame(width: 453).padding(28)
            .background(.white, in: RoundedRectangle(cornerRadius: 24))
    }
}

private struct Sample: UsageProvider {
    let id: ProviderID
    let snapshot: ProviderSnapshot
    init(_ id: ProviderID, _ plan: String, _ session: Double, _ weekly: Double, _ now: Date) {
        self.id = id
        snapshot = ProviderSnapshot(provider: id, planName: plan, windows: [
            QuotaWindow(kind: .session, usedPercent: session, resetsAt: now + (id == .claude ? 6720 : 10200)),
            QuotaWindow(kind: .weekly, usedPercent: weekly, resetsAt: now + (id == .gemini ? 36000 : id == .claude ? 259200 : 384000))
        ], fetchedAt: now)
    }
    func fetch() async throws -> ProviderSnapshot { snapshot }
}
