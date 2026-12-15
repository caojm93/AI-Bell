# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

<!--
Impeccable 4.0.2 has no macOS platform token. `adaptive` is used only to route
future work through native guidance. The macOS app is the collector and
primary client. The optional cloud dashboard supports phones and computers.
-->

## Users

AI Bell is for macOS developers who use Claude Code, Codex, or another
supported coding agent locally and want to check their remaining session or
weekly allowance without opening a CLI, visiting a provider dashboard, or
leaving their current coding workflow.

## Product Purpose

AI Bell helps people notice when a weekly AI allowance is nearly gone or
about to reset with much of it unused. The Mac menu bar shows remaining
allowance and reset time. Optional cloud reminders reach a Mac or phone.

## Positioning

AI Bell is a native quota reminder. Local viewing uses the user's existing
provider sessions. Hosted and private cloud accounts add alerts, phone
access, and the option to view another Mac without collecting local usage.

## Operating Context

- The app lives in the macOS menu bar without a Dock icon or persistent main
  window.
- At least one supported CLI is normally installed locally. A genuinely absent
  tool is hidden; an installed but signed-out or temporarily unavailable tool
  remains visible with its real status.
- Usage refreshes automatically at a user-selected interval and can be
  refreshed manually.
- Users can choose the provider, primary quota period, and whether percentages
  mean Left or Used. Left is the default.
- Launch at Login is enabled by default and remains user-controllable.
- The Mac app uses Sparkle to check GitHub Releases daily by default. Users
  can turn off scheduled checks or check manually. An update button in the
  panel opens the installer on demand. The feed and archive are signed.

## Capabilities and Constraints

- Supported providers are Claude Code, Codex, Cursor, Antigravity, Gemini, GitHub
  Copilot, Devin, Grok, Kiro, Z.ai, Command Code, and Token Harbor. Gemini also supports a
  locally saved session.
- Claude Code surfaces session, weekly, Sonnet, and Fable quota windows.
- Codex surfaces session, weekly, Spark, and Spark Weekly quota windows.
- Claude Code and Codex also surface banked usage-limit resets and their
  expirations, read-only.
- A session with a known start shows when it will run out at its average
  pace since it started, only when that comes before its reset, and is marked
  with an hourglass in the panel and the menu bar. The estimate comes from
  the current reading alone. Longer windows have no exhaustion estimate.
  The optional cloud service evaluates configured thresholds using the
  provider's weekly reset time.
- Automatic menu-bar selection compares the selected primary period across
  available providers. A pinned provider may fall back to its other primary
  period when the selected one is absent, but never to a Spark-specific quota.
- Provider percentages are displayed as reported. Progress-bar drawing is
  bounded to a valid visual range, and calculated remaining percentages are
  bounded to `0...100`.
- Credentials are discovered locally and used only with the corresponding
  first-party provider. Secrets must never be printed, logged, or sent to any
  other service.
- The app keeps readings in memory. When enabled, the chosen cloud
  service stores selected quota data and status, including a 30-day hourly
  history. Provider credential rotations may be written to the existing local
  credential store to keep the user's CLI session valid.
- macOS 26 or newer is required. The app is implemented natively with SwiftUI
  and AppKit and distributed as a universal `arm64`/`x86_64` application.
- Low idle CPU use, small memory footprint, fast startup, stability, and a
  compact non-scrolling primary experience are binding quality requirements.
- OpenUsage is the technical authority for current provider authentication and
  usage contracts. The older KDE widget is only a reference for product
  simplicity, not provider implementation.

## Brand Commitments

- The product name is **AI Bell**.
- The Mac panel keeps its compact native controls and matches the web app’s
  [light and dark colors](docs/design.md) with opaque, bordered cards.
- Claude Code and Codex use recognizable monochrome provider marks in the menu
  bar and panel.
- Product language stays concise, factual, and unobtrusive.
- The project is open source under the MIT License. Provider trademarks identify
  their respective services and do not imply endorsement.

## Evidence on Hand

- Product positioning, installation, behavior, and privacy claims:
  `README.md`
- Current product images, rendered from the real views with made-up data by
  `scripts/render_readme_images.sh`: `docs/images/overview-zh.png`,
  `docs/images/alerts-zh.png`, and their English counterparts
- App and provider identity assets:
  `AIBell/Assets.xcassets/`
- Researched provider behavior and limitations:
  `docs/provider-contracts.md`
- Native implementation:
  `AIBell/AIBellApp.swift`, `AIBell/Views/`, and `AIBell/Providers/`
- Automated behavior, visual sizing, theme, provider-state, and accessibility
  coverage: `AIBellTests/`
- Release process: `docs/releasing.md` and `docs/releases/`

No customer testimonials, usage benchmarks, pricing, enterprise claims, or
third-party endorsements are established. Future product work must not invent
them.

## Product Principles

1. **Glance, understand, return to work.** Every interaction should minimize
   time and attention away from the user's coding task.
2. **Show provider truth.** Prefer current first-party contracts and explicit
   states over inferred usage, fabricated estimates, or stale technical
   assumptions.
3. **Privacy is architectural.** Keep provider credentials on the Mac. Share quota
   readings only with the service the user selects and enables.
4. **Native efficiency is part of the product.** Visual polish cannot justify
   sustained idle work, instability, excess complexity, or resource waste.
5. **Absence and failure are different states.** Hide unsupported local tools,
   but explain sign-out, expiry, rate limits, stale data, and transient failures
   honestly.

## Accessibility & Inclusion

Preserve native keyboard and assistive-technology behavior, meaningful
accessibility labels, appearance-aware semantic colors, readable light and dark
appearances, and Reduce Transparency support. Status and meaning must never
depend on color alone.
