using HelmetCartel.Data;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Repositories;
using HelmetCartelOrderingAndManagementSys.Services;
using HelmetCartelOrderingAndManagementSys.Hubs;
using Microsoft.EntityFrameworkCore;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.AspNetCore.Authentication.Cookies;
using System.Security.Claims;
using System.Threading.RateLimiting;

var builder = WebApplication.CreateBuilder(args);
var connectionString = builder.Configuration.GetConnectionString("DefaultConnection");
if (string.IsNullOrWhiteSpace(connectionString))
    throw new InvalidOperationException("Set ConnectionStrings__DefaultConnection before starting Helmet Cartel.");
Runtime.WebRoot = Path.Combine(builder.Environment.ContentRootPath,"wwwroot");
builder.Services.AddDbContext<ProcedureDb>(o => o.UseSqlServer(connectionString));
builder.Services.AddScoped<IDbConnectionFactory,DbConnectionFactory>();
builder.Services.AddScoped<IProductRepository,ProductRepository>();
builder.Services.AddScoped<IReviewRepository,ReviewRepository>();
builder.Services.AddScoped<IUserRepository,UserRepository>();
builder.Services.AddScoped<AdminDataRepository>();
builder.Services.AddScoped<OrderRepository>();
builder.Services.AddScoped<IOrderRepository>(services => services.GetRequiredService<OrderRepository>());
builder.Services.AddScoped<IInventoryRepository,InventoryRepository>();
builder.Services.AddScoped<IInventoryService,InventoryService>();
builder.Services.AddScoped<IReturnRepository,ReturnRepository>();
builder.Services.AddScoped<ShoppingRepository>();
builder.Services.AddScoped<VoucherRepository>();
builder.Services.AddScoped<IHitPaySignatureValidator,HitPaySignatureValidator>();
builder.Services.AddHttpClient<IHitPayService, HitPayService>();
builder.Services.AddScoped<IOrderService,OrderService>();
builder.Services.AddScoped<OrderNotifications>();
builder.Services.AddScoped<AuthService>();
builder.Services.AddScoped<IAuthService,AuthService>();
builder.Services.AddControllersWithViews(o => o.Filters.Add(new AutoValidateAntiforgeryTokenAttribute()));
builder.Services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme).AddCookie(o => {
    o.LoginPath="/Account/Login";
    o.AccessDeniedPath="/Account/Login";
    o.Events.OnValidatePrincipal = async context =>
    {
        var id = context.Principal?.FindFirstValue(ClaimTypes.NameIdentifier);
        if (!int.TryParse(id, out var userId))
        {
            context.RejectPrincipal();
            return;
        }
        var repository = context.HttpContext.RequestServices.GetRequiredService<IUserRepository>();
        var email = context.Principal?.FindFirstValue(ClaimTypes.Email);
        if (string.IsNullOrWhiteSpace(email))
        {
            context.RejectPrincipal();
            return;
        }
        var user = await repository.GetUserByEmailAsync(email);
        if (user == null || user.Id != userId || !user.IsActive || user.RoleName != context.Principal?.FindFirstValue(ClaimTypes.Role))
            context.RejectPrincipal();
    };
});
builder.Services.AddAuthorization();
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    options.AddPolicy("account-entry", context => RateLimitPartition.GetFixedWindowLimiter(
        context.Connection.RemoteIpAddress?.ToString() ?? "local",
        _ => new FixedWindowRateLimiterOptions { PermitLimit = 20, Window = TimeSpan.FromMinutes(1) }));
});
builder.Services.AddSignalR();
var app=builder.Build();
if (!app.Environment.IsDevelopment()) app.UseExceptionHandler("/error");
app.Use(async (context, next) =>
{
    var path = context.Request.Path.Value ?? "";
    var match = System.Text.RegularExpressions.Regex.Match(path,
        "^/(?:Pages/)?Admin/(?:[^/]+/)?(Dashboard|Orders|OrderDetail|Inventory|POS|Catalog|CatalogItem|Users|Payments|Reports|Reviews|Vouchers|Returns)[.]aspx$",
        System.Text.RegularExpressions.RegexOptions.IgnoreCase);
    if (HttpMethods.IsGet(context.Request.Method) && match.Success)
    {
        context.Response.Redirect("/Admin/" + match.Groups[1].Value + context.Request.QueryString);
        return;
    }
    await next();
});
app.UseStaticFiles();
app.UseRouting();
app.UseRateLimiter();
app.UseAuthentication();
app.UseAuthorization();
app.Map("/error", () => Results.Problem());
app.MapControllers();
app.MapControllerRoute("default","{controller=Store}/{action=Index}/{id?}");
app.MapHub<InventoryHub>("/hubs/inventory");
app.MapHub<OrderHub>("/hubs/orders");
app.MapHub<CustomerOrderHub>("/hubs/customer-orders");
InventoryHub.Channel=app.Services.GetRequiredService<IHubContext<InventoryHub>>();
OrderHub.Channel=app.Services.GetRequiredService<IHubContext<OrderHub>>();
OrderHub.CustomerChannel=app.Services.GetRequiredService<IHubContext<CustomerOrderHub>>();
app.Run();


