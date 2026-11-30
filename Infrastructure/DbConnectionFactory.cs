using Microsoft.Data.SqlClient;
using System.Data;
namespace HelmetCartelOrderingAndManagementSys.Infrastructure;

public interface IDbConnectionFactory { IDbConnection CreateConnection(); }
public sealed class DbConnectionFactory(IConfiguration configuration) : IDbConnectionFactory
{
    public IDbConnection CreateConnection() => new SqlConnection(configuration.GetConnectionString("DefaultConnection"));
}
