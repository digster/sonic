# Architecture

**Status: nothing is implemented yet.** This file documents the architecture
that exists in the code, so it stays a stub until the first component lands.
The proposed design lives in [docs/PLAN.md §4](docs/PLAN.md#4-architecture).

## Intended shape (to be replaced by what is actually built)

- Two native apps with no shared code: `apps/apple` (Swift/SwiftUI) and
  `apps/android` (Kotlin/Compose).
- No backend. Each app fetches RSS feeds and audio directly and keeps all data
  in a local database.
- One shared artefact: `subscriptions.json` in a public GitHub "library"
  repository. The Mac app writes it through a local git clone (direct push or
  pull request). The Android app reads it over unauthenticated HTTPS.
- The contract between the apps is the JSON Schema and fixtures in `schema/`
  plus the feed corpus in `fixtures/feeds/`, enforced by tests on both sides.

## Update rule

When a component is built, replace the matching bullet above with a section
describing the real structure: key files, data flow, and the commands needed to
build, test and debug it.
