# WayLoo app stack

This repository is a public-facing snapshot of the WayLoo development stack, a crowd-sourced public-toilet map. It contains the iOS and Android clients, the static website, and selected backend modules. It does not include production credentials, production datasets, the API routes (auth, admin, moderation), deployment history, or the original repository's Git history.

**Building a map app of your own?** Read [docs/LESSONS.md](docs/LESSONS.md): what we learned about server-side clustering, SQLite/D1 costs, keeping old app versions working, data imports, opening hours, moderation and privacy.

## Stack

- iOS: Swift and SwiftUI
- Android: Kotlin and Jetpack Compose
- Backend: TypeScript, Hono, Cloudflare Workers and D1
- Web: static HTML, CSS and JavaScript
- Maps: Apple MapKit on iOS and MapLibre on Android

## Repository layout

```text
ios/       iOS app and Live Activity extension
android/   Android app
backend/   Worker configuration and selected source modules
           src/services/map-features.ts  viewport clustering, bbox index trick, filters
           src/services/opening-hours.ts "open now" in the place's own time zone
           src/services/cache-key.ts     canonical edge-cache keys
web/       static website (the /map page needs the website Worker, not included)
docs/      LESSONS.md
```

## Local development

- **iOS:** copy `ios/Secrets.example.swift` to `ios/urinoMAPA/Configuration/Secrets.swift` (gitignored) and fill in your own RevenueCat and TelemetryDeck keys, set your own signing team in Xcode, then open `ios/urinoMAPA.xcodeproj`. `Configuration/ApiConfig.plist` points at the WayLoo API; change it to your own backend.
- **Android:** open `android/` in Android Studio. Keys are read from `android/local.properties` (gitignored) or environment variables: `TELEMETRYDECK_APP_ID`, `MAPTILER_KEY`, `REVENUECAT_KEY`, `GOOGLE_WEB_CLIENT_ID`.
- **Backend modules:** `cd backend && npm ci && npm test && npm run typecheck`. The published modules are pure query builders tested in Node; `wrangler.jsonc` is kept as a reference for D1 and rate-limiter bindings and uses placeholder database ids.

Configure local credentials outside the repository. Do not commit API keys, signing material, production database exports, or real user information. Mobile SDK identifiers embedded in a shipped app should be treated as public client identifiers and restricted in their provider consoles.

## Data and imports

The app reads map and place data through its backend. Import workflows should use a reviewed, reproducible pipeline: keep source attribution, validate and preview proposed rows, use synthetic identities in local checks, and apply reviewed migrations/imports only through the project owner's authorized environment. This public snapshot omits production exports and bulk import datasets.

Before using any source data, check its license and attribution requirements. OpenStreetMap data is subject to the Open Database License; other providers may have separate terms.

## Configuration

Create local configuration from the platform's own setup screens or environment variables. Never place server secrets in client applications. Production Worker secrets belong in Cloudflare's secret store; local development values belong in ignored local files.

## License

The source code in this repository is licensed under the MIT License. Third-party assets and dependencies retain their own licenses; see their accompanying notices.
