# Kyiv Region Light Monitor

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

Every push to `main` builds the web version (`npx expo export --platform web`) and publishes it to GitHub Pages at https://str1ml1ch.github.io/kyiv-light/ through [.github/workflows/deploy.yml](.github/workflows/deploy.yml). On an iPhone, open the link in Safari, tap Share, then **Add to Home Screen**. Favorites and the last group are stored in the browser on that device. Push notifications work in native iOS and Android builds, not the web version or Expo Go; configure the Azure service and `EXPO_PUBLIC_NOTIFICATION_API_URL` as described in [server/README.md](server/README.md).

The Android APK uses the Flutter app in `flutter_app/`. Expo push notifications are used by the React Native iPhone app; Flutter Android registers Firebase Cloud Messaging tokens with the Azure service. Configure the Firebase client secrets and Azure FCM service account as described in [flutter_app/README.md](flutter_app/README.md) and [server/README.md](server/README.md) before building the notification-enabled APK.

## Data and limitations

The app requests the Kyiv region JSON from the independent [outage-data-ua mirror](https://github.com/Baskerville42/outage-data-ua) every 10 seconds while it is open and active, and refreshes immediately after returning to the foreground. The mirror collects data from the public DTEK website; the app does **not** call DTEK directly. DTEK's website uses bot protection, and the mirror, GitHub, or network caches may update less often than the app checks. Failed requests leave the last successful data visible with a warning; the mirror's own failure status is also shown.

Schedules are not a live measurement of power. Emergency outages can override them, and unknown or missing hourly values are shown as unknown, not as power available. DTEK notices are displayed prominently. For authoritative information, check [DTEK Kyiv regional electricity networks](https://www.dtek-krem.com.ua/ua/shutdowns). The Azure service checks for schedule changes and upcoming scheduled outages independently of the phone app.
