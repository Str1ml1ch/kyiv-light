# Light schedule API (.NET)

This .NET 10 Azure Functions isolated-worker app uses Entity Framework Core with Azure SQL. A timer function fetches the [uapowerguardkit outage-data mirror](https://github.com/uapowerguardkit/outage-data-ua) every 10 minutes and stores the latest validated JSON payload in `ScheduleSnapshots`. Each refresh compares today and tomorrow with the previous snapshot, appending one `ScheduleChanges` record for each changed group and date. Newly published and withdrawn schedules are recorded too. The first snapshot establishes the baseline.

`GET /api/schedule` returns the latest payload in the format consumed by the clients. `GET /api/changes?groups=1.1&groups=6.2&limit=100` returns the newest history entries for the requested favorite groups. The history is append-only; the Functions app creates its table idempotently so existing databases receive it without replacing `ScheduleSnapshots`. Notification registration and delivery have been removed.

## Configuration

Set `FUNCTIONS_WORKER_RUNTIME=dotnet-isolated`, `AzureWebJobsStorage` (required by the Functions timer), `SCHEDULE_SOURCE_URL` (optional; defaults to the mirror above), and `ConnectionStrings__ScheduleDatabase`. The SQL connection uses Azure AD Default authentication:

```text
Server=tcp:light-check.database.windows.net,1433;Initial Catalog=free-sql-db-3350981;Encrypt=True;TrustServerCertificate=False;Connection Timeout=30;Authentication="Active Directory Default";
```

Grant the Function App identity and local developer access to the database. EF Core creates the `ScheduleSnapshots` table on first use, so the SQL identity needs permission to create the table initially. Keep connection strings in Function App settings or local secret configuration.

For local use, copy `local.settings.sample.json` to `local.settings.json`, configure SQL access and `AzureWebJobsStorage`, then run `func start`. Publish with `dotnet publish -c Release`. The timer runs every 10 minutes; the endpoint returns HTTP 503 until the first successful fetch.
