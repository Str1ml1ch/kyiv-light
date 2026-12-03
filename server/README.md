# Azure Functions notification service (.NET)

This is a .NET 10 Azure Functions isolated-worker app. It stores device subscriptions, per-group daily schedule fingerprints, and sent reminder IDs in Azure Table Storage. A timer polls the outage-data-ua mirror every 10 minutes, sends a push when a known group/day schedule changes, and sends a reminder at the first poll in the 10-minute window starting 30 minutes before a transition into a scheduled `off` period. Push delivery uses Expo Push Notifications for iOS and Android.

## Deploy

1. Create an Azure Functions v4 app configured for .NET isolated and .NET 10. On Linux, use Flex Consumption or another supported plan for .NET 10.
2. Publish the `server/` project with `dotnet publish -c Release`. Configure Function App settings `AzureWebJobsStorage` (storage connection string), `FUNCTIONS_WORKER_RUNTIME=dotnet-isolated`, and `EXPO_ACCESS_TOKEN`. `SCHEDULE_SOURCE_URL` is optional; the function defaults to the public schedule mirror.
3. The app defaults to `https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net`; set `EXPO_PUBLIC_NOTIFICATION_API_URL` at build time to override it. Build and distribute iOS and Android apps with EAS; remote push is unavailable in Expo Go and the web build.
4. On a physical phone, tap **Увімкнути сповіщення** and allow notifications. The phone subscribes only to favorite groups. The app syncs subscriptions whenever favorites change and removes all subscriptions when the favorites list becomes empty.

The registration route is `POST /api/subscriptions`. Its JSON body has `token`, `provider` (`expo` or `fcm`), `installId`, and `groups`; an empty `groups` array clears that token's subscriptions. Tables are created automatically on first use. For FCM delivery, add `FIREBASE_SERVICE_ACCOUNT_JSON` as a secret Function App setting (and optionally `FIREBASE_PROJECT_ID`); use a Firebase service account with permission to send FCM messages. For local development, copy `local.settings.sample.json` to `local.settings.json`, configure storage and push credentials, then run `func start` from this directory. `UseDevelopmentStorage=true` requires Azurite.
