# Kyiv Region Light for Android

This is the Flutter Android app. It loads schedule data from `GET /api/schedule` on the .NET Azure Functions service at `https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net`.

Favorites are stored on this device. No account or sign-in is required. The **Монітор змін** tab shows schedule updates for favorited groups, including tomorrow when the source publishes it.

The history comes from `GET /api/changes?groups=1.1&groups=6.2` on the .NET Functions service. The service keeps the latest payload in `ScheduleSnapshots` and appends detected date/group changes to `ScheduleChanges`.

## Android notifications

Notifications use Firebase Cloud Messaging and Azure Functions. On first launch, the app asks for notification permission. After a favorite group is selected, it subscribes this installation to that group's `schedule_<group>` topic; no account or sign-in is required. Azure sends alerts when tomorrow's schedule is first published, when a favorite group's schedule changes, and about 30 minutes before definite power-on/off transitions.

To enable Firebase for a local Android build, register Android app ID `com.kyivregion.kyiv_light` in the Firebase project, enable Firebase Cloud Messaging, and place its `google-services.json` at `flutter_app/android/app/google-services.json`. This file is ignored by Git. Set `FIREBASE_PROJECT_ID` and `FIREBASE_SERVICE_ACCOUNT_JSON` as Azure Function App settings; the service-account JSON must stay server-side. Without both configurations, the app and schedule API continue to work, but push notifications are disabled.
