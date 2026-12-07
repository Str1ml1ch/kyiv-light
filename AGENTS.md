# Platform implementation guidance

- For Android-specific app changes, make the changes in the Flutter app under `flutter_app/`. Favorites are stored locally with SharedPreferences; there is no Flutter sign-in flow.
- For iOS-specific app changes, make the changes in the React Native app at the repository root (for example, `App.js`).
- When a change is intended to affect both platforms, update both implementations so their behavior stays consistent.
- Keep shared backend or web changes in their existing codebase; do not treat them as Android- or iOS-specific UI changes.
- The shared .NET 10 Azure Functions and Entity Framework Core backend lives in `server/`. It reads and stores the latest light schedule in Azure SQL and serves it from `GET /api/schedule`.
- Both app clients must fetch schedule data from the .NET endpoint, not from the upstream schedule API. Keep the returned JSON compatible with the existing schedule parsers.
- `GET /api/schedule` returns the latest snapshot. `GET /api/changes?groups=1.1&groups=6.2` returns append-only history records for the requested favorite groups. The Functions timer compares today and tomorrow whenever it refreshes, and records newly published, changed, or withdrawn group/day schedules in `ScheduleChanges`.
- The Flutter **Монітор змін** view must remain filtered by locally saved favorite groups; do not require an account to use it.
- The React Native **Монітор змін** view in `App.js` must stay aligned with Flutter and fetch only the locally saved favorite groups from `GET /api/changes`.
- The notification and push registration flow has been removed. Do not add notification dependencies, permissions, UI, or backend routes unless the user explicitly requests them.
- Configure the SQL connection as `ConnectionStrings__ScheduleDatabase`; never commit local settings or secrets.

## Deployment guide

### Android Flutter APK

- The Android release is built from `flutter_app/` by `.github/workflows/android-apk.yml` after a push to `main` that changes `flutter_app/**` or that workflow. It can also be started with GitHub Actions **workflow_dispatch**.
- The workflow uses Flutter stable `3.50.1`, Java 21, and runs `flutter pub get`, `flutter analyze`, and `flutter test` before signing and building the release APK.
- `flutter analyze` returns failure for lint-level info diagnostics in this project. Fix every reported issue (including `curly_braces_in_flow_control_structures`) before expecting the APK build to run.
- Release signing requires the GitHub Actions secrets `ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD`. The workflow writes temporary signing files; never check in the keystore or `android/key.properties`.
- On success, the workflow overwrites the `kyiv-light.apk` asset in GitHub Release tag `apk-latest`. The stable download is `https://github.com/Str1ml1ch/kyiv-light/releases/download/apk-latest/kyiv-light.apk`.
- Verify the workflow conclusion and confirm the release asset's `Last-Modified` timestamp or file size changed. A successful source push alone does not mean a new APK was built.

### iOS React Native app and Expo OTA

- The iPhone app is the React Native app at the repository root. OTA updates are published to Expo project `kyiv-region-light`, owner `str1ml1ch`, branch/channel `main`, using runtime version `1.0.0`.
- From the repository root, publish the current JavaScript/assets to both native platforms with EAS CLI:

  ```powershell
  $env:CI = "1"
  npx eas update --branch main --message "Describe the update" --environment production
  Remove-Item Env:CI
  ```

- If the update should target only iOS, add `--platform ios`. With no platform flag, EAS publishes iOS and Android bundles; this command does not deploy the GitHub Pages site.
- EAS must be authenticated as the Expo project owner or a permitted collaborator. Check the command output for `Published!`, the branch, runtime, platform, update group ID, and dashboard URL. The phone must have a compatible installed binary and network access; the update is downloaded by Expo Updates when the app checks for updates/restarts.
- OTA updates only carry JavaScript and assets. Changes to native modules, app permissions, bundle identifiers, or other native configuration require a new native build and distribution through the appropriate iOS/Android channel.

### GitHub Pages web app

- `.github/workflows/deploy.yml` deploys the Expo web app on every push to `main` or by **workflow_dispatch**. It runs `npm ci`, `npm test`, `npx expo export --platform web`, copies `dist/index.html` to `dist/404.html`, uploads a Pages artifact, and deploys it.
- The public site is `https://str1ml1ch.github.io/kyiv-light/`; Expo's configured web base path is `/kyiv-light`.
- Verify the Pages workflow completed successfully and the public page returns HTTP 200 with a newly built bundle. A Pages artifact lookup/API error can fail only the final deployment step even after the export and artifact upload succeeded; retry the workflow and verify the public bundle afterward.

### .NET Azure Functions API

- The Azure Functions isolated-worker app is `server/KyivLight.Functions.csproj`; the Function App is `light-schedule` in Poland Central. The deployment target is defined by the local Visual Studio One Deploy publish profile under `server/Properties/PublishProfiles/`.
- Build locally with `dotnet build server/KyivLight.Functions.csproj -c Release`. For local Functions execution, configure `server/local.settings.json` from `local.settings.sample.json` and run `func start`. Keep `local.settings.json` and `*.pubxml.user` private; they may contain credentials.
- Publish through Visual Studio's **Publish** action using the One Deploy profile for `light-schedule`, with the signed-in Azure account. `dotnet publish` creates a publish package but does not itself deploy the app. Do not copy or expose publish credentials or database secrets.
- Required Azure settings include `FUNCTIONS_WORKER_RUNTIME=dotnet-isolated`, `AzureWebJobsStorage`, and `ConnectionStrings__ScheduleDatabase`; the optional upstream URL setting is `SCHEDULE_SOURCE_URL`. Grant the Function App identity database access. The timer refreshes every 10 minutes and ensures the `ScheduleSnapshots` and `ScheduleChanges` tables exist.
- Production base URL: `https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net`. Verify `GET /api/schedule` and `GET /api/changes?groups=6.1&limit=100` directly after deployment. An empty `{"changes":[]}` is a valid response when no changes have been recorded; HTTP 404 means the change function route is not currently indexed/deployed. Check the Function App's function load errors and publish output if routes fail.
- The Azure portal Functions list can show a load error even when some routes work. Use the direct API checks and portal diagnostics to distinguish an indexing issue from an empty change history.
