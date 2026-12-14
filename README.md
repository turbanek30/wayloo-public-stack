# WayLoo app stack

This repository is a public-facing snapshot of the WayLoo development stack. It contains the iOS and Android clients, the web client, and selected backend scaffolding. It does not include production credentials, production datasets, deployment history, or the original repository's Git history.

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
web/       website and map preview
```

## Local development

Open `ios/urinoMAPA.xcodeproj` in Xcode, or open `android/` in Android Studio. Backend development uses Node.js and Wrangler; install dependencies in `backend/` with `npm install` and run the local Worker with `npm run dev` where the backend package scripts support it.

Configure local credentials outside the repository. Do not commit API keys, signing material, production database exports, or real user information. Mobile SDK identifiers embedded in a shipped app should be treated as public client identifiers and restricted in their provider consoles.

## Data and imports

The app reads map and place data through its backend. Import workflows should use a reviewed, reproducible pipeline: keep source attribution, validate and preview proposed rows, use synthetic identities in local checks, and apply reviewed migrations/imports only through the project owner's authorized environment. This public snapshot omits production exports and bulk import datasets.

Before using any source data, check its license and attribution requirements. OpenStreetMap data is subject to the Open Database License; other providers may have separate terms.

## Configuration

Create local configuration from the platform's own setup screens or environment variables. Never place server secrets in client applications. Production Worker secrets belong in Cloudflare's secret store; local development values belong in ignored local files.

## License

The source code in this repository is licensed under the MIT License. Third-party assets and dependencies retain their own licenses; see their accompanying notices.
