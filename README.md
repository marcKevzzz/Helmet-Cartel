# Helmet Cartel MVC

Helmet Cartel is a helmet storefront and operations portal built with ASP.NET Core MVC, Razor, .NET 10, EF Core, SQL Server stored procedures, and SignalR. It includes customer shopping, in-store POS, order fulfillment, inventory, returns, and reports.

## Run locally

Install the .NET 10 SDK specified in [global.json](global.json) and SQL Server. The development profile uses Windows authentication against `.\SQLEXPRESS` and listens on `http://localhost:5179`.

- **Existing Helmet Cartel database:** Point the app at the existing database with `ConnectionStrings__DefaultConnection` or .NET user secrets. The app does not run schema changes at startup.
- **Fresh database:** Run the following against a SQL Server instance without a database named `HelmetCartelDB`. The installer creates the schema, stored procedures, and lookup data. The storefront starts with an empty catalog and no accounts, orders, or payments.

  ```powershell
  sqlcmd -S '.\SQLEXPRESS' -E -C -b -i database/install.sql
  ```

  In SQL Server Management Studio, enable SQLCMD Mode before running the installer. For older databases that lack the catalog lookup and duplicate-check procedures, review [migration 57](database/57_catalog_duplicate_validation.sql) before running it.

```powershell
dotnet restore
dotnet run
```

Open the storefront at [localhost:5179](http://localhost:5179/) and the operations portal at [localhost:5179/Admin](http://localhost:5179/Admin). On a fresh install, register an account and have the SQL Server administrator assign it the `Admin` role. For example, run this in a query window connected to the intended Helmet Cartel database, replacing the sample email with the account you registered.

```sql
DECLARE @AdminEmail nvarchar(256) = N'admin@example.com';
UPDATE dbo.Users
SET RoleId = (SELECT Id FROM dbo.Roles WHERE Name = N'Admin')
WHERE Email = @AdminEmail;
```

Sign out and back in to load the new role. Use **Catalog → Add Helmet Model** to populate the storefront. Existing legacy password hashes are supported. New and changed passwords use ASP.NET Core Identity's password hasher.

## Continuous integration

GitHub Actions restores NuGet packages, builds in Release mode, and checks that the app publishes on pushes and pull requests targeting `main`. The workflow can also be started manually. These checks run without SQL Server or HitPay credentials. Dependabot checks NuGet packages, the .NET SDK, and GitHub Actions weekly.

## Configure and publish

[.env.example](.env.example) documents the environment variables. ASP.NET Core uses the process environment. For local secrets, use `dotnet user-secrets set "ConnectionStrings:DefaultConnection" "<your connection string>"`. For deployment, set the equivalent environment variables through your host's secret settings.

```powershell
dotnet publish HelmetCartel.csproj -c Release -o artifacts/publish
```

Deploy the publish folder to a host with the ASP.NET Core 10 runtime. Set `ConnectionStrings__DefaultConnection` and supply a SQL account with the access the application needs. Use a trusted SQL Server certificate in production and serve the app over HTTPS. Run `dotnet HelmetCartel.dll` from the publish folder or use the host's ASP.NET Core integration.

Persist the ASP.NET Core Data Protection keys across restarts and instances. Persist and back up `wwwroot/Content/images/uploads` separately from the publish folder. For a migrated database, bring over any existing product images referenced by that database from your authorized local asset copy. Keep database backups, credentials, and runtime uploads out of Git.

### Payments

Cash on pickup and cash on delivery use the existing stored-procedure workflows. For local simulation, set `HitPay__SimulationMode=true` in Development. Live HitPay requires `HitPay__ApiKey`, `HitPay__Salt`, and `HitPay__PublicBaseUrl` with the site's HTTPS origin. Set `HitPay__BaseUrl` for the intended provider environment.

### Data access

EF Core handles catalog lookups, updates, and transactions. SqlClient calls stored procedures, including calls that share the catalog editor's transaction. Sales reports use a top-five donut and offer daily sales as CSV.
