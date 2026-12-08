using System.Net;
using System.Text.Json;
using System.Web;
using Microsoft.Azure.Functions.Worker;
using Microsoft.Azure.Functions.Worker.Http;
using Microsoft.Extensions.Logging;

public sealed class Functions(ScheduleService schedules, NotificationService notifications, ILogger<Functions> logger)
{
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web);

    [Function("GetSchedule")]
    public async Task<HttpResponseData> GetSchedule(
        [HttpTrigger(AuthorizationLevel.Anonymous, "get", Route = "schedule")] HttpRequestData request,
        CancellationToken cancellationToken)
    {
        var payload = await schedules.GetLatestAsync(cancellationToken);
        var response = request.CreateResponse(payload is null ? HttpStatusCode.ServiceUnavailable : HttpStatusCode.OK);
        response.Headers.Add("Cache-Control", "no-store");
        response.Headers.Add("Access-Control-Allow-Origin", "*");
        if (payload is null)
        {
            await response.WriteAsJsonAsync(new { error = "Schedule data has not been loaded yet." }, cancellationToken);
            return response;
        }
        response.Headers.Add("Content-Type", "application/json; charset=utf-8");
        await response.WriteStringAsync(payload, cancellationToken);
        return response;
    }

    [Function("GetScheduleChanges")]
    public async Task<HttpResponseData> GetScheduleChanges(
        [HttpTrigger(AuthorizationLevel.Anonymous, "get", Route = "changes")] HttpRequestData request,
        CancellationToken cancellationToken)
    {
        var query = HttpUtility.ParseQueryString(request.Url.Query);
        var groups = query.GetValues("groups") ?? [];
        var limit = int.TryParse(query["limit"], out var requestedLimit) ? requestedLimit : 100;
        var changes = await schedules.GetChangesAsync(groups, limit, cancellationToken);
        var response = request.CreateResponse(HttpStatusCode.OK);
        response.Headers.Add("Cache-Control", "no-store");
        response.Headers.Add("Access-Control-Allow-Origin", "*");
        var body = new
        {
            changes = changes.Select(change => new
            {
                id = change.Id,
                scheduleDate = change.ScheduleDate.ToString("yyyy-MM-dd"),
                group = change.GroupName,
                previousSchedule = ParseSchedule(change.BeforeSchedule),
                currentSchedule = ParseSchedule(change.AfterSchedule),
                detectedAt = change.DetectedAt,
            }),
        };
        response.Headers.Add("Content-Type", "application/json; charset=utf-8");
        await response.WriteStringAsync(JsonSerializer.Serialize(body, JsonOptions), cancellationToken);
        return response;
    }

    private static JsonElement? ParseSchedule(string? payload)
    {
        if (payload is null) return null;
        using var document = JsonDocument.Parse(payload);
        return document.RootElement.Clone();
    }

    [Function("RefreshSchedule")]
    public async Task RefreshSchedule([TimerTrigger("0 */10 * * * *", UseMonitor = true)] TimerInfo timer,
        CancellationToken cancellationToken)
    {
        try
        {
            var refreshStartedAt = DateTimeOffset.UtcNow;
            await schedules.RefreshAsync(cancellationToken);
            var payload = await schedules.GetLatestAsync(cancellationToken);
            if (payload is not null)
            {
                await notifications.NotifyScheduleChangesAsync(refreshStartedAt, cancellationToken);
            }
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Could not refresh the light schedule from its source API.");
            throw;
        }
    }

    [Function("SendScheduleTransitionReminders")]
    public async Task SendScheduleTransitionReminders(
        [TimerTrigger("0 * * * * *", UseMonitor = true)] TimerInfo timer,
        CancellationToken cancellationToken)
    {
        try
        {
            var payload = await schedules.GetLatestAsync(cancellationToken);
            if (payload is null)
            {
                logger.LogWarning("Skipping transition notifications because no schedule snapshot is available.");
                return;
            }

            await notifications.NotifyUpcomingTransitionsAsync(payload, DateTimeOffset.UtcNow, cancellationToken);
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Could not send light transition reminders.");
            throw;
        }
    }
}
