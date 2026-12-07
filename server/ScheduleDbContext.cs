using Microsoft.EntityFrameworkCore;

public sealed class ScheduleDbContext(DbContextOptions<ScheduleDbContext> options) : DbContext(options)
{
    public DbSet<ScheduleSnapshot> ScheduleSnapshots => Set<ScheduleSnapshot>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.Entity<ScheduleSnapshot>(entity =>
        {
            entity.ToTable("ScheduleSnapshots");
            entity.HasKey(snapshot => snapshot.Id);
            entity.Property(snapshot => snapshot.Payload).HasColumnType("nvarchar(max)").IsRequired();
            entity.Property(snapshot => snapshot.FetchedAt).HasColumnType("datetimeoffset");
        });
    }
}

public sealed class ScheduleSnapshot
{
    public int Id { get; set; }
    public required string Payload { get; set; }
    public DateTimeOffset FetchedAt { get; set; }
}
