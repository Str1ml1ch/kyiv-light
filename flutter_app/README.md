# Kyiv Region Light for Android

This is the Flutter Android app. It loads schedule data from `GET /api/schedule` on the .NET Azure Functions service at `https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net`.

Favorites are stored on this device. No account or sign-in is required. The **Монітор змін** tab shows schedule updates for favorited groups, including tomorrow when the source publishes it.

The history comes from `GET /api/changes?groups=1.1&groups=6.2` on the .NET Functions service. The service keeps the latest payload in `ScheduleSnapshots` and appends detected date/group changes to `ScheduleChanges`.
