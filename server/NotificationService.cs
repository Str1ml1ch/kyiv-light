using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Azure;
using Azure.Data.Tables;
using Microsoft.Extensions.Configuration;
using System.Collections.Concurrent;
using Google.Apis.Auth.OAuth2;

public sealed class NotificationService(IHttpClientFactory httpClientFactory, IConfiguration configuration)
{
    private const string ZoneId = "Europe/Kyiv";
    private const string DefaultScheduleUrl = "https://raw.githubusercontent.com/Baskerville42/outage-data-ua/main/data/kyiv-region.json";
    private static readonly Dictionary<string, string[]> StateCodes = new()
    {
        ["yes"] = ["on", "on"], ["no"] = ["off", "off"], ["maybe"] = ["maybe", "maybe"],
        ["first"] = ["off", "on"], ["second"] = ["on", "off"],
        ["mfirst"] = ["maybe", "on"], ["msecond"] = ["on", "maybe"]
    };

    private readonly TableServiceClient _tableService = new(configuration["AzureWebJobsStorage"]
        ?? throw new InvalidOperationException("App setting AzureWebJobsStorage is required."));
    private readonly ConcurrentDictionary<string, Lazy<Task<TableClient>>> _tables = new();
    private TimeZoneInfo KyivZone => TimeZoneInfo.FindSystemTimeZoneById(ZoneId);

    public async Task SaveSubscriptionAsync(string token, string provider, string? installId, IReadOnlyCollection<string> groups,
        IEnumerable<string> supportedGroups, CancellationToken cancellationToken)
    {
        var client = await GetTableAsync("Subscriptions", cancellationToken);
        var rowKey = Sha256(token);
        foreach (var group in supportedGroups)
        {
            if (groups.Contains(group))
            {
                var entity = new TableEntity(group, rowKey)
                {
                    ["token"] = token,
                    ["provider"] = provider,
                    ["installId"] = installId is null ? string.Empty : installId[..Math.Min(100, installId.Length)],
                    ["updatedAt"] = DateTimeOffset.UtcNow
                };
                await client.UpsertEntityAsync(entity, TableUpdateMode.Replace, cancellationToken);
            }
            else
            {
                try { await client.DeleteEntityAsync(group, rowKey, cancellationToken: cancellationToken); }
                catch (RequestFailedException ex) when (ex.Status == 404) { }
            }
        }
    }

    public async Task PollScheduleAsync(IEnumerable<string> groups, CancellationToken cancellationToken)
    {
        var url = configuration["SCHEDULE_SOURCE_URL"] ?? DefaultScheduleUrl;
        using var response = await httpClientFactory.CreateClient().GetAsync(url, cancellationToken);
        response.EnsureSuccessStatusCode();
        await using var stream = await response.Content.ReadAsStreamAsync(cancellationToken);
        using var payload = await JsonDocument.ParseAsync(stream, cancellationToken: cancellationToken);
        var days = ReadDays(payload.RootElement);
        var now = DateTimeOffset.UtcNow;
        var today = FormatKyivDate(now);
        var dayMap = days.ToDictionary(d => d.Date, d => d);
        var stateTable = await GetTableAsync("ScheduleStates", cancellationToken);

        foreach (var group in groups)
        {
            var changes = new List<(string RowKey, string Signature)>();
            var scheduleChanged = false;
            foreach (var day in days.Where(d => string.CompareOrdinal(d.Date, today) >= 0))
            {
                var rowKey = $"{group}-{day.Date}";
                var signature = string.Join(',', ReadSlots(day.Groups, group));
                TableEntity? previous = null;
                try { previous = await stateTable.GetEntityAsync<TableEntity>("groups", rowKey, cancellationToken: cancellationToken); }
                catch (RequestFailedException ex) when (ex.Status == 404) { }
                changes.Add((rowKey, signature));
                if (previous is not null && !string.Equals(previous.GetString("signature"), signature, StringComparison.Ordinal))
                    scheduleChanged = true;
            }

            if (scheduleChanged)
                await NotifyGroupAsync(group, "Графік змінився", $"Оновився графік відключень для групи {group}.",
                    new Dictionary<string, string> { ["group"] = group, ["kind"] = "schedule_changed" }, cancellationToken);

            foreach (var change in changes)
            {
                var entity = new TableEntity("groups", change.RowKey)
                {
                    ["signature"] = change.Signature,
                    ["checkedAt"] = now
                };
                await stateTable.UpsertEntityAsync(entity, TableUpdateMode.Replace, cancellationToken);
            }
        }

        foreach (var offset in new[] { 0, 1 })
        {
            var date = DateOnly.Parse(today).AddDays(offset).ToString("yyyy-MM-dd");
            if (!dayMap.TryGetValue(date, out var day)) continue;
            var previousDate = DateOnly.Parse(date).AddDays(-1).ToString("yyyy-MM-dd");
            foreach (var group in groups)
            {
                var slots = ReadSlots(day.Groups, group);
                var previousSlots = dayMap.TryGetValue(previousDate, out var previousDay)
                    ? ReadSlots(previousDay.Groups, group)
                    : Enumerable.Repeat("unknown", 48).ToArray();
                for (var slot = 0; slot < slots.Length; slot++)
                {
                    var prior = slot == 0 ? previousSlots[47] : slots[slot - 1];
                    if (slots[slot] != "off" || prior is "off" or "unknown") continue;
                    var localStart = DateTime.SpecifyKind(DateOnly.Parse(date).ToDateTime(TimeOnly.MinValue).AddMinutes(slot * 30), DateTimeKind.Unspecified);
                    var outageAt = new DateTimeOffset(TimeZoneInfo.ConvertTimeToUtc(localStart, KyivZone));
                    var dueAt = outageAt.AddMinutes(-30);
                    if (now < dueAt || now >= dueAt.AddMinutes(10)) continue;

                    var eventKey = Sha256($"{group}:{date}:{slot}")[..48];
                    var sentTable = await GetTableAsync("SentAlerts", cancellationToken);
                    try { _ = await sentTable.GetEntityAsync<TableEntity>("events", eventKey, cancellationToken: cancellationToken); continue; }
                    catch (RequestFailedException ex) when (ex.Status == 404) { }

                    var time = $"{slot / 2:00}:{(slot % 2) * 30:00}";
                    await NotifyGroupAsync(group, "Відключення за 30 хвилин",
                        $"За графіком групи {group} світло вимкнуть о {time}.",
                        new Dictionary<string, string> { ["group"] = group, ["kind"] = "outage_soon", ["date"] = date, ["slot"] = slot.ToString() }, cancellationToken);
                    await sentTable.UpsertEntityAsync(new TableEntity("events", eventKey) { ["sentAt"] = now }, TableUpdateMode.Replace, cancellationToken);
                }
            }
        }
    }

    private async Task NotifyGroupAsync(string group, string title, string body, Dictionary<string, string> data, CancellationToken cancellationToken)
    {
        var subscriptions = await GetTableAsync("Subscriptions", cancellationToken);
        var expoTokens = new List<string>();
        var fcmTokens = new List<string>();
        await foreach (var entity in subscriptions.QueryAsync<TableEntity>(e => e.PartitionKey == group, cancellationToken: cancellationToken))
        {
            if (entity.GetString("token") is not { Length: > 0 } token) continue;
            var provider = entity.GetString("provider") ?? "expo";
            if (provider == "fcm") fcmTokens.Add(token);
            else expoTokens.Add(token);
        }
        if (expoTokens.Count == 0 && fcmTokens.Count == 0) return;
        var client = httpClientFactory.CreateClient();
        if (expoTokens.Count > 0)
        {
            var accessToken = RequiredSetting("EXPO_ACCESS_TOKEN");
            foreach (var batch in expoTokens.Chunk(100))
            {
                var messages = batch.Select(token => new { to = token, title, body, sound = "default", priority = "high", data });
                using var request = new HttpRequestMessage(HttpMethod.Post, "https://exp.host/--/api/v2/push/send")
                {
                    Content = JsonContent.Create(messages)
                };
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", accessToken);
                request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
                using var response = await client.SendAsync(request, cancellationToken);
                response.EnsureSuccessStatusCode();
            }
        }
        if (fcmTokens.Count > 0)
        {
            var serviceAccountJson = RequiredSetting("FIREBASE_SERVICE_ACCOUNT_JSON");
            using var serviceAccount = JsonDocument.Parse(serviceAccountJson);
            var projectId = configuration["FIREBASE_PROJECT_ID"] ?? serviceAccount.RootElement.GetProperty("project_id").GetString();
            if (string.IsNullOrWhiteSpace(projectId)) throw new InvalidOperationException("Firebase project ID is missing.");
            var credential = CredentialFactory.FromJson<ServiceAccountCredential>(serviceAccountJson)
                .ToGoogleCredential()
                .CreateScoped("https://www.googleapis.com/auth/firebase.messaging");
            var bearer = await credential.UnderlyingCredential.GetAccessTokenForRequestAsync();
            foreach (var token in fcmTokens)
            {
                using var request = new HttpRequestMessage(HttpMethod.Post, $"https://fcm.googleapis.com/v1/projects/{projectId}/messages:send")
                {
                    Content = JsonContent.Create(new { message = new { token, notification = new { title, body }, data } })
                };
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
                using var response = await client.SendAsync(request, cancellationToken);
                response.EnsureSuccessStatusCode();
            }
        }
    }

    private async Task<TableClient> GetTableAsync(string name, CancellationToken cancellationToken)
    {
        var task = _tables.GetOrAdd(name, tableName => new Lazy<Task<TableClient>>(async () =>
        {
            var table = _tableService.GetTableClient(tableName);
            await table.CreateIfNotExistsAsync(CancellationToken.None);
            return table;
        })).Value;
        return await task.WaitAsync(cancellationToken);
    }

    private List<ScheduleDay> ReadDays(JsonElement root)
    {
        if (!root.TryGetProperty("fact", out var fact) || !fact.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Object)
            throw new InvalidDataException("Schedule source format is invalid.");
        var result = new List<ScheduleDay>();
        foreach (var property in data.EnumerateObject())
        {
            if (!long.TryParse(property.Name, out var timestamp) || property.Value.ValueKind != JsonValueKind.Object) continue;
            var localDate = TimeZoneInfo.ConvertTime(DateTimeOffset.FromUnixTimeSeconds(timestamp), KyivZone).ToString("yyyy-MM-dd");
            result.Add(new ScheduleDay(localDate, property.Value.Clone()));
        }
        return result;
    }

    private static string[] ReadSlots(JsonElement groups, string group)
    {
        var slots = new List<string>(48);
        if (!groups.TryGetProperty($"GPV{group}", out var groupDay) || groupDay.ValueKind != JsonValueKind.Object)
            return Enumerable.Repeat("unknown", 48).ToArray();
        for (var hour = 1; hour <= 24; hour++)
        {
            var code = groupDay.TryGetProperty(hour.ToString(), out var value) ? value.GetString() : null;
            slots.AddRange(StateCodes.TryGetValue(code ?? string.Empty, out var pair) ? pair : ["unknown", "unknown"]);
        }
        return slots.ToArray();
    }

    private string FormatKyivDate(DateTimeOffset value) => TimeZoneInfo.ConvertTime(value, KyivZone).ToString("yyyy-MM-dd");
    private string RequiredSetting(string name) => configuration[name] is { Length: > 0 } value
        ? value : throw new InvalidOperationException($"App setting {name} is required.");
    private static string Sha256(string value) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(value))).ToLowerInvariant();
    private sealed record ScheduleDay(string Date, JsonElement Groups);
}
