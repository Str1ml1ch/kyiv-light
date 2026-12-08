using Google.Apis.Auth.OAuth2;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Internal;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

public sealed class NotificationService(
    IHttpClientFactory clients,
    IDbContextFactory<ScheduleDbContext> dbContextFactory,
    IConfiguration configuration,
    ILogger<NotificationService> logger)
{
    private static readonly TimeZoneInfo KyivTimeZone = TimeZoneInfo.FindSystemTimeZoneById("Europe/Kyiv");
    private static readonly string[] Scopes = ["https://www.googleapis.com/auth/firebase.messaging"];
    private const string EnsureDeliveriesTableSql = "IF OBJECT_ID(N'dbo.NotificationDeliveries', N'U') IS NULL CREATE TABLE [dbo].[NotificationDeliveries] ([EventKey] nvarchar(200) NOT NULL CONSTRAINT [PK_NotificationDeliveries] PRIMARY KEY, [SentAt] datetimeoffset NOT NULL);";
    private readonly SemaphoreSlim _credentialLock = new(1, 1);
    private GoogleCredential? _credential;

    public bool IsConfigured =>
        !string.IsNullOrWhiteSpace(configuration["FIREBASE_PROJECT_ID"]) &&
        !string.IsNullOrWhiteSpace(configuration["FIREBASE_SERVICE_ACCOUNT_JSON"]);

    public async Task SendGroupAsync(string eventKey, string group, string title, string body, CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(configuration["FIREBASE_PROJECT_ID"]))
        {
            logger.LogWarning("Skipping notification {EventKey}: FIREBASE_PROJECT_ID is not configured.", eventKey);
            return;
        }

        await using var db = await dbContextFactory.CreateDbContextAsync(cancellationToken);
        await db.Database.ExecuteSqlRawAsync(EnsureDeliveriesTableSql, cancellationToken);
        if (await db.NotificationDeliveries.AsNoTracking().AnyAsync(row => row.EventKey == eventKey, cancellationToken)) return;

        try
        {
            var credential = await GetCredentialAsync(cancellationToken);
            var accessToken = await ((ITokenAccess)credential).GetAccessTokenForRequestAsync(cancellationToken: cancellationToken);
            var projectId = configuration["FIREBASE_PROJECT_ID"]!;
            using var request = new HttpRequestMessage(HttpMethod.Post,
                $"https://fcm.googleapis.com/v1/projects/{Uri.EscapeDataString(projectId)}/messages:send");
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", accessToken);
            request.Content = new StringContent(JsonSerializer.Serialize(new
            {
                message = new
                {
                    topic = TopicFor(group),
                    notification = new { title, body },
                    android = new { priority = "high", notification = new { channel_id = "schedule_alerts" } },
                    data = new Dictionary<string, string> { ["group"] = group, ["event"] = eventKey },
                },
            }), Encoding.UTF8, "application/json");
            using var response = await clients.CreateClient("fcm").SendAsync(request, cancellationToken);
            var responseBody = await response.Content.ReadAsStringAsync(cancellationToken);
            if (!response.IsSuccessStatusCode)
                throw new HttpRequestException($"FCM returned {(int)response.StatusCode}: {responseBody}");

            db.NotificationDeliveries.Add(new NotificationDelivery { EventKey = eventKey, SentAt = DateTimeOffset.UtcNow });
            await db.SaveChangesAsync(cancellationToken);
            logger.LogInformation("Sent notification {EventKey} to group {Group}.", eventKey, group);
        }
        catch (Exception exception)
        {
            logger.LogError(exception, "Failed to send notification {EventKey} to group {Group}.", eventKey, group);
            throw;
        }
    }

    public async Task NotifyScheduleChangesAsync(DateTimeOffset since, CancellationToken cancellationToken)
    {
        await using var db = await dbContextFactory.CreateDbContextAsync(cancellationToken);
        var changes = await db.ScheduleChanges.AsNoTracking()
            .Where(change => change.DetectedAt > since.AddHours(-2))
            .OrderBy(change => change.Id)
            .ToListAsync(cancellationToken);
        foreach (var change in changes)
        {
            var label = change.ScheduleDate == DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(DateTimeOffset.UtcNow, KyivTimeZone).Date)
                ? "сьогодні" : "завтра";
            var text = change.AfterSchedule is null
                ? $"Графік групи {change.GroupName} на {label} скасовано."
                : change.BeforeSchedule is null
                    ? $"Опубліковано графік групи {change.GroupName} на {label}."
                    : $"Графік групи {change.GroupName} на {label} змінено.";
            await SendGroupAsync($"change:{change.Id}", change.GroupName, "Зміна графіка", text, cancellationToken);
        }
    }

    public async Task NotifyUpcomingTransitionsAsync(string payload, DateTimeOffset now, CancellationToken cancellationToken)
    {
        using var document = JsonDocument.Parse(payload);
        var root = document.RootElement;
        if (!root.TryGetProperty("fact", out var fact) || !fact.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Object) return;
        var localNow = TimeZoneInfo.ConvertTime(now, KyivTimeZone);
        // Notify for every not-yet-notified change that is at most 30 minutes away. Deduplication by
        // event key makes this safe to evaluate every minute and lets a missed tick catch up later.
        var start = localNow;
        var end = localNow.AddMinutes(30);
        foreach (var day in data.EnumerateObject())
        {
            if (!long.TryParse(day.Name, out var timestamp) || day.Value.ValueKind != JsonValueKind.Object) continue;
            var date = DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(DateTimeOffset.FromUnixTimeSeconds(timestamp), KyivTimeZone).Date);
            if (date < DateOnly.FromDateTime(localNow.Date) || date > DateOnly.FromDateTime(end.Date)) continue;
            foreach (var groupElement in day.Value.EnumerateObject())
            {
                if (!groupElement.Name.StartsWith("GPV", StringComparison.OrdinalIgnoreCase) || groupElement.Value.ValueKind != JsonValueKind.Object) continue;
                var group = groupElement.Name[3..];
                var states = Enumerable.Range(1, 24)
                    .Select(hour => ReadHourStates(groupElement.Value, hour))
                    .SelectMany(value => value)
                    .ToArray();
                PowerState? beforeMidnight = null;
                var previousDate = date.AddDays(-1);
                foreach (var previousDay in data.EnumerateObject())
                {
                    if (!long.TryParse(previousDay.Name, out var previousTimestamp)) continue;
                    var previousScheduleDate = DateOnly.FromDateTime(
                        TimeZoneInfo.ConvertTime(DateTimeOffset.FromUnixTimeSeconds(previousTimestamp), KyivTimeZone).Date);
                    if (previousScheduleDate == previousDate &&
                        previousDay.Value.TryGetProperty(groupElement.Name, out var previousGroup) &&
                        previousGroup.ValueKind == JsonValueKind.Object)
                    {
                        beforeMidnight = ReadHourStates(previousGroup, 24)[1];
                        break;
                    }
                }
                var localMidnight = DateTime.SpecifyKind(date.ToDateTime(TimeOnly.MinValue), DateTimeKind.Unspecified);
                var dayStart = new DateTimeOffset(TimeZoneInfo.ConvertTimeToUtc(localMidnight, KyivTimeZone));
                for (var slot = 0; slot < states.Length; slot++)
                {
                    var before = slot == 0 ? beforeMidnight ?? PowerState.Unknown : states[slot - 1];
                    var after = states[slot];
                    if (before == after || before == PowerState.Unknown || after == PowerState.Unknown || before == PowerState.Maybe || after == PowerState.Maybe) continue;
                    var transition = TimeZoneInfo.ConvertTime(dayStart.AddMinutes(slot * 30), KyivTimeZone);
                    if (transition <= start || transition > end) continue;
                    var minutes = Math.Max(1, (int)Math.Ceiling((transition - localNow).TotalMinutes));
                    var action = after == PowerState.Off ? "вимкнуть" : "увімкнуть";
                    var key = $"transition:{date:yyyyMMdd}:{group}:{slot}:{after}";
                    await SendGroupAsync(key, group, "Нагадування про графік", $"Через {minutes} хв світло {action} (група {group}).", cancellationToken);
                }
            }
        }
    }

    private async Task<GoogleCredential> GetCredentialAsync(CancellationToken cancellationToken)
    {
        if (_credential is not null) return _credential;
        await _credentialLock.WaitAsync(cancellationToken);
        try
        {
            if (_credential is not null) return _credential;
            var json = configuration["FIREBASE_SERVICE_ACCOUNT_JSON"]
                ?? throw new InvalidOperationException("FIREBASE_SERVICE_ACCOUNT_JSON is not configured.");
            _credential = CredentialFactory.FromJson<ServiceAccountCredential>(NormalizeServiceAccountJson(json))
                .ToGoogleCredential().CreateScoped(Scopes);
            return _credential;
        }
        finally { _credentialLock.Release(); }
    }

    // Accepts the raw service-account JSON, the same JSON wrapped in quotes with escaped inner quotes
    // (as copied from local.settings.json), or the raw JSON base64-encoded.
    internal static string NormalizeServiceAccountJson(string value)
    {
        var text = value.Trim();
        if (text.StartsWith('"') && text.EndsWith('"'))
        {
            try { text = JsonSerializer.Deserialize<string>(text)!.Trim(); } catch (JsonException) { }
        }
        if (!text.StartsWith('{'))
        {
            try { text = Encoding.UTF8.GetString(Convert.FromBase64String(text)).Trim(); } catch (FormatException) { }
        }
        if (text.StartsWith("{\\\"", StringComparison.Ordinal))
            text = text.Replace("\\\"", "\"").Replace("\\\\", "\\");
        return text;
    }

    public static string TopicFor(string group) => $"schedule_{group.Replace('.', '_')}";

    private static PowerState[] ReadHourStates(JsonElement schedule, int hour)
    {
        if (!schedule.TryGetProperty(hour.ToString(), out var value) || value.ValueKind != JsonValueKind.String)
            return [PowerState.Unknown, PowerState.Unknown];
        return value.GetString()?.Trim().ToLowerInvariant() switch
        {
            "yes" => [PowerState.On, PowerState.On],
            "no" => [PowerState.Off, PowerState.Off],
            "first" => [PowerState.Off, PowerState.On],
            "second" => [PowerState.On, PowerState.Off],
            "maybe" => [PowerState.Maybe, PowerState.Maybe],
            "mfirst" => [PowerState.Maybe, PowerState.On],
            "msecond" => [PowerState.On, PowerState.Maybe],
            _ => [PowerState.Unknown, PowerState.Unknown],
        };
    }

    private enum PowerState { Unknown, Maybe, On, Off }
}
