using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging;

public sealed class ScheduleService(
    IHttpClientFactory clients,
    IDbContextFactory<ScheduleDbContext> dbContextFactory,
    IConfiguration configuration,
    ILogger<ScheduleService> logger)
{
    private const string DefaultSourceUrl = "https://raw.githubusercontent.com/uapowerguardkit/outage-data-ua/main/data/kyiv-region.json";
    private const string CreateChangesTableSql = """
        IF OBJECT_ID(N'dbo.ScheduleChanges', N'U') IS NULL
        BEGIN
            BEGIN TRY
                CREATE TABLE [dbo].[ScheduleChanges]
                (
                    [Id] int IDENTITY(1,1) NOT NULL CONSTRAINT [PK_ScheduleChanges] PRIMARY KEY,
                    [ScheduleDate] date NOT NULL,
                    [GroupName] nvarchar(16) NOT NULL,
                    [BeforeSchedule] nvarchar(max) NULL,
                    [AfterSchedule] nvarchar(max) NULL,
                    [DetectedAt] datetimeoffset NOT NULL
                );
                CREATE INDEX [IX_ScheduleChanges_GroupName_DetectedAt]
                    ON [dbo].[ScheduleChanges] ([GroupName], [DetectedAt]);
            END TRY
            BEGIN CATCH
                IF OBJECT_ID(N'dbo.ScheduleChanges', N'U') IS NULL THROW;
            END CATCH
        END
        """;
    private static readonly TimeZoneInfo KyivTimeZone = TimeZoneInfo.FindSystemTimeZoneById("Europe/Kyiv");

    public async Task<string?> GetLatestAsync(CancellationToken cancellationToken)
    {
        await using var db = await dbContextFactory.CreateDbContextAsync(cancellationToken);
        await db.Database.EnsureCreatedAsync(cancellationToken);
        var snapshot = await db.ScheduleSnapshots.AsNoTracking().SingleOrDefaultAsync(item => item.Id == 1, cancellationToken);
        return snapshot?.Payload;
    }

    public async Task<IReadOnlyList<ScheduleChange>> GetChangesAsync(
        IEnumerable<string> requestedGroups,
        int limit,
        CancellationToken cancellationToken)
    {
        var groups = requestedGroups
            .Select(group => group.Trim())
            .Where(group => group.Length is > 0 and <= 16)
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .Take(12)
            .ToArray();
        if (groups.Length == 0) return [];

        await using var db = await dbContextFactory.CreateDbContextAsync(cancellationToken);
        await db.Database.EnsureCreatedAsync(cancellationToken);
        await EnsureChangesTableAsync(db, cancellationToken);
        return await db.ScheduleChanges.AsNoTracking()
            .Where(change => groups.Contains(change.GroupName))
            .OrderByDescending(change => change.DetectedAt)
            .ThenByDescending(change => change.Id)
            .Take(Math.Clamp(limit, 1, 300))
            .ToListAsync(cancellationToken);
    }

    public async Task RefreshAsync(CancellationToken cancellationToken)
    {
        var sourceUrl = configuration["SCHEDULE_SOURCE_URL"] ?? DefaultSourceUrl;
        using var response = await clients.CreateClient("schedule-source").GetAsync(sourceUrl, cancellationToken);
        response.EnsureSuccessStatusCode();
        var payload = await response.Content.ReadAsStringAsync(cancellationToken);
        using var document = JsonDocument.Parse(payload);
        if (!document.RootElement.TryGetProperty("fact", out var fact) ||
            !fact.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Object)
            throw new InvalidDataException("Schedule source returned an unsupported payload.");

        await using var db = await dbContextFactory.CreateDbContextAsync(cancellationToken);
        await db.Database.EnsureCreatedAsync(cancellationToken);
        await EnsureChangesTableAsync(db, cancellationToken);
        var existing = await db.ScheduleSnapshots.SingleOrDefaultAsync(item => item.Id == 1, cancellationToken);
        var previousSchedules = existing is null
            ? new Dictionary<(DateOnly Date, string Group), string>()
            : ExtractGroupSchedules(existing.Payload);
        var currentSchedules = ExtractGroupSchedules(payload);
        var today = DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(DateTimeOffset.UtcNow, KyivTimeZone).Date);
        var tomorrow = today.AddDays(1);
        var detectedAt = DateTimeOffset.UtcNow;

        foreach (var key in previousSchedules.Keys.Union(currentSchedules.Keys))
        {
            if (key.Date < today || key.Date > tomorrow) continue;

            previousSchedules.TryGetValue(key, out var before);
            currentSchedules.TryGetValue(key, out var after);
            if (before is null && after is null) continue;
            if (before is null && existing is null) continue;
            if (before is not null && after is not null && SchedulesMatch(before, after)) continue;

            db.ScheduleChanges.Add(new ScheduleChange
            {
                ScheduleDate = key.Date,
                GroupName = key.Group,
                BeforeSchedule = before,
                AfterSchedule = after,
                DetectedAt = detectedAt,
            });
        }

        if (existing is null)
        {
            db.ScheduleSnapshots.Add(new ScheduleSnapshot { Payload = payload, FetchedAt = DateTimeOffset.UtcNow });
        }
        else
        {
            existing.Payload = payload;
            existing.FetchedAt = DateTimeOffset.UtcNow;
        }
        await db.SaveChangesAsync(cancellationToken);
        logger.LogInformation("Stored schedule with {DayCount} days and recorded {ChangeCount} group changes at {FetchedAt}.",
            data.EnumerateObject().Count(), db.ChangeTracker.Entries<ScheduleChange>().Count(entry => entry.State == EntityState.Unchanged), detectedAt);
    }

    private static async Task EnsureChangesTableAsync(ScheduleDbContext db, CancellationToken cancellationToken) =>
        await db.Database.ExecuteSqlRawAsync(CreateChangesTableSql, cancellationToken);

    private static Dictionary<(DateOnly Date, string Group), string> ExtractGroupSchedules(string payload)
    {
        using var document = JsonDocument.Parse(payload);
        var root = document.RootElement;
        if (!root.TryGetProperty("fact", out var fact) ||
            !fact.TryGetProperty("data", out var data) ||
            data.ValueKind != JsonValueKind.Object)
        {
            throw new InvalidDataException("Schedule payload has no daily data.");
        }

        var schedules = new Dictionary<(DateOnly Date, string Group), string>();
        foreach (var day in data.EnumerateObject())
        {
            if (!long.TryParse(day.Name, out var timestamp) || day.Value.ValueKind != JsonValueKind.Object) continue;
            var scheduleDate = DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(DateTimeOffset.FromUnixTimeSeconds(timestamp), KyivTimeZone).Date);
            foreach (var group in day.Value.EnumerateObject())
            {
                if (!group.Name.StartsWith("GPV", StringComparison.OrdinalIgnoreCase) || group.Value.ValueKind != JsonValueKind.Object) continue;
                var name = group.Name[3..];
                schedules[(scheduleDate, name)] = group.Value.GetRawText();
            }
        }
        return schedules;
    }

    private static bool SchedulesMatch(string before, string after)
    {
        using var previous = JsonDocument.Parse(before);
        using var current = JsonDocument.Parse(after);
        for (var hour = 1; hour <= 24; hour++)
        {
            if (!string.Equals(GetHour(previous.RootElement, hour), GetHour(current.RootElement, hour), StringComparison.OrdinalIgnoreCase))
                return false;
        }
        return true;
    }

    private static string? GetHour(JsonElement schedule, int hour)
    {
        if (!schedule.TryGetProperty(hour.ToString(), out var value)) return null;
        return value.ValueKind == JsonValueKind.String ? value.GetString()?.Trim() : value.GetRawText();
    }
}
