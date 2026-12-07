using Microsoft.EntityFrameworkCore;

public sealed class ScheduleDbContext(DbContextOptions<ScheduleDbContext> options) : DbContext(options)
{
    public DbSet<ScheduleSnapshot> ScheduleSnapshots => Set<ScheduleSnapshot>();
    public DbSet<ScheduleChange> ScheduleChanges => Set<ScheduleChange>();
    public DbSet<NotificationDelivery> NotificationDeliveries => Set<NotificationDelivery>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.Entity<ScheduleSnapshot>(entity =>
        {
            entity.ToTable("ScheduleSnapshots");
            entity.HasKey(snapshot => snapshot.Id);
            entity.Property(snapshot => snapshot.Payload).HasColumnType("nvarchar(max)").IsRequired();
            entity.Property(snapshot => snapshot.FetchedAt).HasColumnType("datetimeoffset");
        });

        modelBuilder.Entity<ScheduleChange>(entity =>
        {
            entity.ToTable("ScheduleChanges");
            entity.HasKey(change => change.Id);
            entity.Property(change => change.ScheduleDate).HasColumnType("date");
            entity.Property(change => change.GroupName).HasMaxLength(16).IsRequired();
            entity.Property(change => change.BeforeSchedule).HasColumnType("nvarchar(max)");
            entity.Property(change => change.AfterSchedule).HasColumnType("nvarchar(max)");
            entity.Property(change => change.DetectedAt).HasColumnType("datetimeoffset");
            entity.HasIndex(change => new { change.GroupName, change.DetectedAt });
        });

        modelBuilder.Entity<NotificationDelivery>(entity =>
        {
            entity.ToTable("NotificationDeliveries");
            entity.HasKey(delivery => delivery.EventKey);
            entity.Property(delivery => delivery.EventKey).HasMaxLength(200);
            entity.Property(delivery => delivery.SentAt).HasColumnType("datetimeoffset");
        });
    }
}

public sealed class ScheduleSnapshot
{
    public int Id { get; set; }
    public required string Payload { get; set; }
    public DateTimeOffset FetchedAt { get; set; }
}

public sealed class ScheduleChange
{
    public int Id { get; set; }
    public DateOnly ScheduleDate { get; set; }
    public required string GroupName { get; set; }
    public string? BeforeSchedule { get; set; }
    public string? AfterSchedule { get; set; }
    public DateTimeOffset DetectedAt { get; set; }
}

public sealed class NotificationDelivery
{
    public required string EventKey { get; set; }
    public DateTimeOffset SentAt { get; set; }
}
