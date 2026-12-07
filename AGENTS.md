# Platform implementation guidance

- For Android-specific app changes, make the changes in the Flutter app under `flutter_app/`. Favorites are stored locally with SharedPreferences; there is no Flutter sign-in flow.
- For iOS-specific app changes, make the changes in the React Native app at the repository root (for example, `App.js`).
- When a change is intended to affect both platforms, update both implementations so their behavior stays consistent.
- Keep shared backend or web changes in their existing codebase; do not treat them as Android- or iOS-specific UI changes.
- The shared .NET 10 Azure Functions and Entity Framework Core backend lives in `server/`. It reads and stores the latest light schedule in Azure SQL and serves it from `GET /api/schedule`.
- Both app clients must fetch schedule data from the .NET endpoint, not from the upstream schedule API. Keep the returned JSON compatible with the existing schedule parsers.
- `GET /api/schedule` returns the latest snapshot. `GET /api/changes?groups=1.1&groups=6.2` returns append-only history records for the requested favorite groups. The Functions timer compares today and tomorrow whenever it refreshes, and records newly published, changed, or withdrawn group/day schedules in `ScheduleChanges`.
- The Flutter **Монітор змін** view must remain filtered by locally saved favorite groups; do not require an account to use it.
- The notification and push registration flow has been removed. Do not add notification dependencies, permissions, UI, or backend routes unless the user explicitly requests them.
- Configure the SQL connection as `ConnectionStrings__ScheduleDatabase`; never commit local settings or secrets.
