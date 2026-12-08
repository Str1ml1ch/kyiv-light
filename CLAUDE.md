# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

`AGENTS.md` holds the authoritative platform and deployment rules (APK workflow, Expo OTA, GitHub Pages, Azure Functions publish). Read it before changing or deploying anything. This file only adds the commands and architecture overview.

## Architecture

One product (Kyiv-region DTEK outage schedule monitor), three codebases that must stay behaviorally consistent:

- **`server/`** – .NET 10 Azure Functions (isolated worker) + EF Core on Azure SQL. `ScheduleService` fetches the upstream schedule mirror (`SCHEDULE_SOURCE_URL`, default outage-data-ua); the `RefreshSchedule` timer (every 10 min) stores the latest snapshot in `ScheduleSnapshots` and diffs today/tomorrow into the append-only `ScheduleChanges` table. HTTP routes in `Functions.cs`: `GET /api/schedule` (latest snapshot) and `GET /api/changes?groups=1.1&groups=6.2&limit=N`. Tables are created on demand by the service, not by migrations.
- **`flutter_app/`** – Android app (`lib/main.dart` UI, `schedule.dart` parsing/models, `widgets.dart`). Favorites are in SharedPreferences; no sign-in.
- **Repo root (`App.js`, `schedule.js`)** – Expo React Native app for iOS, also exported as the GitHub Pages web build. `schedule.js` is the parser covered by `test/schedule.test.js`.

Rules that span files:
- Both clients fetch only from the .NET API, never upstream. The returned JSON must stay compatible with **both** parsers (`flutter_app/lib/schedule.dart` and `schedule.js`).
- The **Монітор змін** view exists in both `main.dart` and `App.js`, calls `/api/changes` only with locally saved favorite groups, and must not require an account. Change both together.
- Platform-specific change → edit only that platform's app (Android = Flutter, iOS = React Native root); cross-platform change → edit both.

Notification caveat: `AGENTS.md` says the notification/push flow was removed and must not be extended unless asked, but `server/NotificationService.cs`, the `SendScheduleTransitionReminders` timer in `Functions.cs`, and `flutter_app/lib/notifications.dart` (Firebase Messaging) currently exist with uncommitted edits. Don't build on them unless the user asks.

## Commands

Root (Expo app / web):
```sh
npm install
npm start                # expo start
npm test                 # node --test (test/schedule.test.js)
node --test test/schedule.test.js   # single test file
node --test --test-name-pattern="name"   # single test by name
npx expo export --platform web      # what the Pages workflow runs
```
On PowerShell with script execution disabled, use `npm.cmd`. OTA publish: see `AGENTS.md`.

Flutter (`cd flutter_app`):
```sh
flutter pub get
flutter analyze          # CI fails on info-level lints too (e.g. curly_braces_in_flow_control_structures)
flutter test
flutter test test/schedule_test.dart --plain-name "name"   # single test
```

Server:
```sh
dotnet build server/KyivLight.Functions.csproj -c Release
cd server && func start  # needs local.settings.json copied from local.settings.sample.json
```
There is no .NET test project. Deploy only via Visual Studio One Deploy publish (`dotnet publish` does not deploy).

## Notes

- `README.md` is partly stale (e.g. it mentions Firebase sign-in/cloud favorites; `AGENTS.md` is correct that favorites are local-only).
- Keep `server/local.settings.json`, `*.pubxml.user`, `android/key.properties` and keystores out of git. `dist/`, `server/bin`, `server/obj` are build output.
