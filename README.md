# Sonic

A personal, ad-free podcast player for Mac and Android, with iOS and web
planned. No account, no server, no tracking.

Subscriptions, saved episodes, listening progress and history, and playlists
sync between devices
through a private folder in the owner's Google Drive, which both apps read and
write. Nothing is published, and each app also works on its own. Everything
else (episodes, downloads) stays on each device in its platform's own storage.

## Status

Planning. No application code yet.

## Documents

| File | Contents |
| --- | --- |
| [docs/plan.html](docs/plan.html) | The build plan in one document: requirements, open decisions, architecture, Google Drive sync design, feature scope, mockups of the phone and Mac screens with the design rules, colour themes and design options, roadmap, testing approach, risks, and the feature comparison of the leading podcast apps |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Architecture of what is actually built (a stub until code lands) |

The plan is a single self-contained HTML page. GitHub shows its source, so
open the file in a browser to read it. The same file is published as a Claude
artifact, private to the owner, where it can be commented on:
<https://claude.ai/artifact/CktVSVHNHv1xJ8p4ET1DJX>.

## Planned layout

```
apps/apple/      Swift / SwiftUI app for macOS, later iOS
apps/android/    Kotlin / Jetpack Compose app
schema/          JSON Schemas and fixtures for the Drive sync files
fixtures/feeds/  Real-world RSS feed corpus used by both parsers' tests
tools/           uv-managed Python utilities (Spotify import, OPML, validation)
docs/            The build plan
```

## License

[MIT](LICENSE)
