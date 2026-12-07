# Kyiv Region Light Monitor

The Android Flutter app keeps favorites locally and includes a **Монітор змін** tab for schedule updates to favorite groups. The .NET Functions timer stores the latest schedule and appends date/group change records, including newly published tomorrow schedules.

An Expo React Native app for DTEK Kyiv **region** outage schedule groups 6.1 and 5.1. Select either group; the choice is saved on the device.

## Run

Install Node.js 22.13+ or 24.3+, then from this folder:

```sh
npm install
npm start
```

On Windows PowerShell, use `npm.cmd install` and `npm.cmd start` if script execution is disabled.

Open the QR code in Expo Go on an Android phone, or use the Expo Go camera on iOS. The phone and computer should be on the same network. Press `a` for an Android emulator or `i` for an iOS simulator (the iOS simulator requires macOS and Xcode). Use `npm test` for schedule parsing tests.

## Web version (works with the computer off)

Every push to `main` builds the web version (`npx expo export --platform web`) and publishes it to GitHub Pages through [.github/workflows/deploy.yml](.github/workflows/deploy.yml). Favorites and the last group are stored on the device.

The Android APK uses the Flutter app in `flutter_app/`. Both clients request schedule data from the .NET Azure Functions API described in [server/README.md](server/README.md). Firebase remains in use for account sign-in and cloud favorites in the Flutter app; schedule notifications have been removed.

## Data and limitations

The Azure Function polls the independent [outage-data-ua mirror](https://github.com/Baskerville42/outage-data-ua) every 10 minutes and stores the latest schedule in Azure SQL. Apps read that stored JSON from `GET /api/schedule` and refresh while active. The mirror collects data from the public DTEK website; the app does **not** call DTEK directly. DTEK's website uses bot protection, and the mirror, GitHub, or network caches may update less often than the app checks. Failed requests leave the last successful data visible with a warning; the mirror's own failure status is also shown.

Schedules are not a live measurement of power. Emergency outages can override them, and unknown or missing hourly values are shown as unknown, not as power available. DTEK notices are displayed prominently. For authoritative information, check [DTEK Kyiv regional electricity networks](https://www.dtek-krem.com.ua/ua/shutdowns). The Azure service checks for schedule changes and upcoming scheduled outages independently of the phone app.
