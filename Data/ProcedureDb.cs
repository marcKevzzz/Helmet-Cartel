using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using System.Data;
using Microsoft.EntityFrameworkCore.Storage;

namespace HelmetCartel.Data;

public sealed class ProcedureDb(DbContextOptions<ProcedureDb> options) : DbContext(options)
{
    public async Task<List<Dictionary<string, object>>> RowsAsync(string procedure, params SqlParameter[] parameters)
    {
        await Database.OpenConnectionAsync();
        try
        {
            await using var command = Database.GetDbConnection().CreateCommand();
            command.Transaction = Database.CurrentTransaction?.GetDbTransaction();
            command.CommandText = procedure;
            command.CommandType = CommandType.StoredProcedure;
            command.Parameters.AddRange(parameters);
            await using var reader = await command.ExecuteReaderAsync();
            var rows = new List<Dictionary<string,object>>();
            while (await reader.ReadAsync())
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
