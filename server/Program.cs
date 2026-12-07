using Microsoft.Azure.Functions.Worker.Builder;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.EntityFrameworkCore;

var builder = FunctionsApplication.CreateBuilder(args);
builder.Services.AddHttpClient();
builder.Services.AddHttpClient("schedule-source", client => client.Timeout = TimeSpan.FromSeconds(30));
builder.Services.AddHttpClient("fcm", client => client.Timeout = TimeSpan.FromSeconds(15));
var connectionString = builder.Configuration.GetConnectionString("ScheduleDatabase")
    ?? builder.Configuration["SCHEDULE_DATABASE_CONNECTION"]
    ?? throw new InvalidOperationException("Configure ConnectionStrings:ScheduleDatabase or SCHEDULE_DATABASE_CONNECTION.");
builder.Services.AddDbContextFactory<ScheduleDbContext>(options => options.UseSqlServer(connectionString));
builder.Services.AddSingleton<ScheduleService>();
builder.Services.AddSingleton<NotificationService>();
builder.Build().Run();
