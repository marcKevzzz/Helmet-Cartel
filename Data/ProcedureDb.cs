using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using System.Data;
using Microsoft.EntityFrameworkCore.Storage;

namespace HelmetCartel.Data;

public sealed class ProcedureDb(DbContextOptions<ProcedureDb> options) : DbContext(options)
{
    internal DbSet<CatalogProduct> CatalogProducts => Set<CatalogProduct>();
    internal DbSet<CatalogVariant> CatalogVariants => Set<CatalogVariant>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.Entity<CatalogProduct>().ToTable("Products", "dbo");
        var variant = modelBuilder.Entity<CatalogVariant>();
        variant.ToTable("ProductVariants", "dbo");
        variant.Property(row => row.Sku).HasColumnName("SKU").HasMaxLength(100).IsRequired();
        variant.Property(row => row.Size).HasMaxLength(20).IsRequired();
    }

    public Task<List<Dictionary<string, object>>> RowsAsync(string procedure, params SqlParameter[] parameters) =>
        RowsAsync(procedure, CancellationToken.None, parameters);

    public async Task<List<Dictionary<string, object>>> RowsAsync(string procedure, CancellationToken cancellationToken,
        params SqlParameter[] parameters)
    {
        await Database.OpenConnectionAsync(cancellationToken);
        try
        {
            await using var command = Database.GetDbConnection().CreateCommand();
            command.Transaction = Database.CurrentTransaction?.GetDbTransaction();
            command.CommandText = procedure;
            command.CommandType = CommandType.StoredProcedure;
            command.Parameters.AddRange(parameters);
            await using var reader = await command.ExecuteReaderAsync(cancellationToken);
            var rows = new List<Dictionary<string,object>>();
            while (await reader.ReadAsync(cancellationToken))
            {
                var row = new Dictionary<string,object>(StringComparer.OrdinalIgnoreCase);
                for (int i=0; i<reader.FieldCount; i++)
                    row[reader.GetName(i)] = reader.IsDBNull(i) ? null : reader.GetValue(i);
                rows.Add(row);
            }
            return rows;
        }
        finally { await Database.CloseConnectionAsync(); }
    }
}

internal sealed class CatalogProduct
{
    public int Id { get; set; }
    public bool DiscountIsActive { get; set; }
}

internal sealed class CatalogVariant
{
    public int Id { get; set; }
    public int ProductColorId { get; set; }
    public string Sku { get; set; }
    public string Size { get; set; }
}
