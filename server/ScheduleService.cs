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

    public async Task<string?> GetLatestAsync(CancellationToken cancellationToken)
    {
        await using var db = await dbContextFactory.CreateDbContextAsync(cancellationToken);
        await db.Database.EnsureCreatedAsync(cancellationToken);
        var snapshot = await db.ScheduleSnapshots.AsNoTracking().SingleOrDefaultAsync(item => item.Id == 1, cancellationToken);
        return snapshot?.Payload;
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
        var existing = await db.ScheduleSnapshots.SingleOrDefaultAsync(item => item.Id == 1, cancellationToken);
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
        logger.LogInformation("Stored schedule snapshot with {DayCount} days at {FetchedAt}.", data.EnumerateObject().Count(), DateTimeOffset.UtcNow);
    }
}
