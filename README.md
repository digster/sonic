# Sonic

A personal, ad-free podcast player for Mac and Android, with iOS and web
planned. No account, no server, no tracking.

Subscriptions sync through a JSON file in a public GitHub repository: the Mac
app writes it with git, the Android app reads it. Everything else (episodes,
downloads, listening position) stays on each device in its platform's own
storage.

## Status

Planning. No application code yet.

## Documents

| File | Contents |
| --- | --- |
| [docs/FEATURES.md](docs/FEATURES.md) | Feature comparison of the leading podcast apps and the resulting Sonic feature list |
| [docs/PLAN.md](docs/PLAN.md) | Architecture, GitHub sync design, roadmap, testing approach, risks, open decisions |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Architecture of what is actually built (a stub until code lands) |

## Planned layout

```
apps/apple/      Swift / SwiftUI app for macOS, later iOS
apps/android/    Kotlin / Jetpack Compose app
schema/          JSON Schema and fixtures for the shared library file
fixtures/feeds/  Real-world RSS feed corpus used by both parsers' tests
tools/           uv-managed Python utilities (Spotify import, OPML, validation)
docs/            Plan and feature list
```

## License

[MIT](LICENSE)
