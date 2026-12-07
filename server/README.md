# Light schedule API (.NET)

This .NET 10 Azure Functions isolated-worker app uses Entity Framework Core with Azure SQL. A timer function fetches the [uapowerguardkit outage-data mirror](https://github.com/uapowerguardkit/outage-data-ua) every 10 minutes and stores the latest validated JSON payload in `ScheduleSnapshots`. Each refresh compares today and tomorrow with the previous snapshot, appending one `ScheduleChanges` record for each changed group and date. Newly published and withdrawn schedules are recorded too. The first snapshot establishes the baseline.

`GET /api/schedule` returns the latest payload in the format consumed by the clients. `GET /api/changes?groups=1.1&groups=6.2&limit=100` returns the newest history entries for the requested favorite groups. The history is append-only; the Functions app creates its table idempotently so existing databases receive it without replacing `ScheduleSnapshots`.

The 10-minute refresh timer sends Firebase Cloud Messaging notifications to `schedule_<group>` topics for each newly published, changed, or withdrawn group/day schedule. A separate one-minute timer sends about 30 minutes before each definite on/off transition. Delivery event keys are stored in `NotificationDeliveries` to suppress repeat sends. Android subscribes only to the locally selected favorite group; no account or device-token API is used.

## Configuration

Set `FUNCTIONS_WORKER_RUNTIME=dotnet-isolated`, `AzureWebJobsStorage` (required by the Functions timer), `SCHEDULE_SOURCE_URL` (optional; defaults to the mirror above), `ConnectionStrings__ScheduleDatabase`, `FIREBASE_PROJECT_ID`, and `FIREBASE_SERVICE_ACCOUNT_JSON`. Store the Firebase service account JSON as an Azure Function App setting/secret; never put it in the repository or mobile app. Grant that service account Firebase Cloud Messaging API access for the configured Firebase project. The SQL connection uses Azure AD Default authentication:

```text
Server=tcp:light-check.database.windows.net,1433;Initial Catalog=free-sql-db-3350981;Encrypt=True;TrustServerCertificate=False;Connection Timeout=30;Authentication="Active Directory Default";
```

Grant the Function App identity and local developer access to the database. EF Core creates the `ScheduleSnapshots` table on first use, so the SQL identity needs permission to create the table initially. Keep connection strings in Function App settings or local secret configuration.

For local use, copy `local.settings.sample.json` to `local.settings.json`, configure SQL access, `AzureWebJobsStorage`, and Firebase values, then run `func start`. Publish with `dotnet publish -c Release`. The timer runs every 10 minutes; the endpoint returns HTTP 503 until the first successful fetch.
