# Kyiv Region Light for Android

This is the Flutter Android app. Android notifications use Firebase Cloud Messaging and the Azure Function at `https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net`.

## Firebase setup

Register the Android package `com.kyivregion.kyiv_light` in a Firebase project with Cloud Messaging enabled. Add these GitHub Actions repository secrets for the APK workflow:

- `FIREBASE_API_KEY`
- `FIREBASE_APP_ID`
- `FIREBASE_MESSAGING_SENDER_ID`
- `FIREBASE_PROJECT_ID`

Configure the Azure Function App setting `FIREBASE_SERVICE_ACCOUNT_JSON` with a Firebase service account key authorized to send FCM messages. The project ID can also be set as `FIREBASE_PROJECT_ID`. Keep the service-account key out of Git.

When the Firebase values are available, the app asks for notification permission, registers its FCM token, and keeps the server subscription list matched to favorite groups. Clearing favorites clears the subscription.

For a local build, pass the four values using the matching `--dart-define` parameters used in [.github/workflows/android-apk.yml](../.github/workflows/android-apk.yml). Run `flutter analyze` and `flutter test` before building.
