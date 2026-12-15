# Contributing

Thanks for helping make AI Bell better.

## Before you start

- Keep the app focused on lightweight, read-only quota visibility for
  supported coding agents.
- Prefer native macOS APIs and semantic system colors.
- Avoid telemetry and background log scanning. Keep persistent quota history
  within the optional cloud sync service.
- Never include credentials, tokens, or real authentication fixtures.

For a larger change, open an issue first so the scope can be agreed before
implementation.

## Development

Build requirements

- macOS 26 or newer
- Xcode 26.6 or newer
- Swift Package Manager resolves the pinned Sparkle release on first build.

Run the app from the `AIBell` scheme. Run the tests before opening a pull request.

```bash
xcodebuild test \
  -project AIBell.xcodeproj \
  -scheme AIBell \
  -destination 'platform=macOS'
```

## Pull requests

- Keep each pull request narrow.
- Explain the user-facing impact and the reason for the change.
- Add tests for provider parsing, credential handling, store behavior, or
  layout regressions when applicable.
- Include a screenshot for visible UI changes.
- Confirm that no secrets or user-specific paths are included.
