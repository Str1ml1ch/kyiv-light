using System.Net;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Azure.Functions.Worker;
using Microsoft.Azure.Functions.Worker.Http;
using Microsoft.Extensions.Logging;

public sealed class Functions(NotificationService notifications, ILogger<Functions> logger)
{
    private static readonly HashSet<string> Groups = ["1.1", "1.2", "2.1", "2.2", "3.1", "3.2", "4.1", "4.2", "5.1", "5.2", "6.1", "6.2"];
    private static readonly Regex ExpoTokenPattern = new(@"^Expo(Push|PushToken)\[[^\]]+\]$", RegexOptions.Compiled);

    [Function("Subscriptions")]
    public async Task<HttpResponseData> Subscribe(
        [HttpTrigger(AuthorizationLevel.Anonymous, "post", Route = "subscriptions")] HttpRequestData request,
        CancellationToken cancellationToken)
    {
        SubscribeRequest? input;
        try
        {
            input = await JsonSerializer.DeserializeAsync<SubscribeRequest>(request.Body,
                new JsonSerializerOptions(JsonSerializerDefaults.Web), cancellationToken);
        }
        catch (JsonException)
        {
            return await Error(request, HttpStatusCode.BadRequest, "Invalid JSON body.");
        }

        var provider = input?.Provider?.ToLowerInvariant() ?? "expo";
        if (input is null || string.IsNullOrWhiteSpace(input.Token) ||
            (provider == "expo" && !ExpoTokenPattern.IsMatch(input.Token)) ||
            (provider == "fcm" && input.Token.Length < 32) || (provider != "expo" && provider != "fcm") ||
            input.Groups is null || input.Groups.Any(g => !Groups.Contains(g)))
        {
            return await Error(request, HttpStatusCode.BadRequest, "Provide a valid Expo or FCM token and supported groups.");
        }

        try
        {
            await notifications.SaveSubscriptionAsync(input.Token, provider, input.InstallId, input.Groups, Groups, cancellationToken);
            var response = request.CreateResponse(HttpStatusCode.OK);
            await response.WriteAsJsonAsync(new { subscribed = input.Groups }, cancellationToken);
            return response;
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Could not save notification subscription.");
            return await Error(request, HttpStatusCode.InternalServerError, "Unable to save subscription.");
        }
    }

    [Function("ScheduleMonitor")]
    public async Task Monitor([TimerTrigger("0 */10 * * * *", UseMonitor = true)] TimerInfo timer,
        CancellationToken cancellationToken)
    {
        try
        {
            await notifications.PollScheduleAsync(Groups, cancellationToken);
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Schedule monitor failed.");
        }
    }

    private static async Task<HttpResponseData> Error(HttpRequestData request, HttpStatusCode status, string message)
    {
        var response = request.CreateResponse(status);
        await response.WriteAsJsonAsync(new { error = message });
        return response;
    }
}

public sealed record SubscribeRequest(string Token, string InstallId, List<string> Groups, string? Provider = null);
