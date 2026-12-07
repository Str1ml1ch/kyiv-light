# Platform implementation guidance

- For Android-specific app changes, make the changes in the Flutter app under `flutter_app/`.
- For iOS-specific app changes, make the changes in the React Native app at the repository root (for example, `App.js`).
- When a change is intended to affect both platforms, update both implementations so their behavior stays consistent.
- Keep shared backend or web changes in their existing codebase; do not treat them as Android- or iOS-specific UI changes.
- The shared .NET 10 Azure Functions and Entity Framework Core backend lives in `server/`. It reads and stores the latest light schedule in Azure SQL and serves it from `GET /api/schedule`.
- Both app clients must fetch schedule data from the .NET endpoint, not from the upstream schedule API. Keep the returned JSON compatible with the existing schedule parsers.
- The notification and push registration flow has been removed. Do not add notification dependencies, permissions, UI, or backend routes unless the user explicitly requests them.
- Configure the SQL connection as `ConnectionStrings__ScheduleDatabase`; never commit local settings or secrets.
