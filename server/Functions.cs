using System.Net;
using Microsoft.Azure.Functions.Worker;
using Microsoft.Azure.Functions.Worker.Http;
using Microsoft.Extensions.Logging;

public sealed class Functions(ScheduleService schedules, ILogger<Functions> logger)
{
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

    [Function("RefreshSchedule")]
    public async Task RefreshSchedule([TimerTrigger("0 */10 * * * *", UseMonitor = true)] TimerInfo timer,
        CancellationToken cancellationToken)
    {
        try
        {
            await schedules.RefreshAsync(cancellationToken);
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Could not refresh the light schedule from its source API.");
            throw;
        }
    }
}
