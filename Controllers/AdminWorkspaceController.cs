using HelmetCartelOrderingAndManagementSys.Repositories;
using HelmetCartel.Models;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Data.SqlClient;
using System.Globalization;
using System.Text;

namespace HelmetCartel.Controllers;

public record DashboardData(Dictionary<string, object> Metrics, IReadOnlyList<AdminHourlySaleDto> Hourly,
    IReadOnlyList<AdminDailySaleDto> Daily, IReadOnlyList<AdminBrandReportDto> Inventory,
    IReadOnlyList<Dictionary<string, object>> Activity, DateTime Today);

public record ReportData(DateTime Start, DateTime End, IReadOnlyList<AdminDailySaleDto> Daily,
    IReadOnlyList<AdminBrandReportDto> Inventory, IReadOnlyList<AdminSalesPerformanceItemDto> Items,
    AdminSalesBreakdownDto Breakdown);

[Authorize(Roles = "Admin,Staff")]
[Route("Admin")]
public class AdminWorkspaceController(AdminDataRepository admin, OrderRepository orders, HelmetCartel.Data.ProcedureDb procedures) : Controller
{
    private ViewResult Screen(string name, object? model = null)
    {
        ViewData["Section"] = name == "InventoryHistory" ? "Inventory" : name;
        return View($"~/Views/Admin/{name}.cshtml", model);
    }

    [HttpGet(""), HttpGet("Dashboard")]
    public async Task<IActionResult> Dashboard()
    {
        var today = DateTime.UtcNow.Date;
        var includeRevenue = User.IsInRole("Admin");
        var metrics = await procedures.RowsAsync("dbo.sp_AdminDashboard", new SqlParameter("@IncludeRevenue", includeRevenue));
        var hourly = includeRevenue ? await admin.GetHourlySalesAsync(today) : [];
        var daily = includeRevenue ? await admin.GetDailySalesAsync(today.AddDays(-29), today.AddDays(1)) : [];
        return Screen("Dashboard", new DashboardData(metrics.FirstOrDefault() ?? new(StringComparer.OrdinalIgnoreCase),
            hourly, daily, await admin.GetInventoryReportAsync(), await admin.GetRecentActivityAsync(8), today));
    }

    [HttpGet("POS")] public IActionResult Pos() => Screen("POS");
    [HttpGet("Returns")] public IActionResult Returns() => Screen("Returns");
    [HttpGet("Reviews")] public IActionResult Reviews() => Screen("Reviews");
    [HttpGet("Vouchers"), Authorize(Roles = "Admin")] public IActionResult Vouchers() => Screen("Vouchers");

    [HttpGet("Orders")]
    public async Task<IActionResult> Orders(string? search, string? status, string? source, DateTime? date, int page = 1) =>
        Screen("Orders", new AdminTablePage<AdminOrderListItemDto>(await admin.GetOrdersAsync(search, status, source, 500, date), page));

    [HttpGet("OrderDetail")]
    public async Task<IActionResult> OrderDetail(int id, string? orderNumber, string? paymentRef, string? q)
    {
        if (id <= 0 && (orderNumber ?? paymentRef ?? q) is string term && !string.IsNullOrWhiteSpace(term))
            id = (await admin.GetOrdersAsync(term)).FirstOrDefault()?.Id ?? 0;
        if (id <= 0) return NotFound();
        var order = await orders.GetOrderByIdAsync(id);
        return order is null ? NotFound() : Screen("OrderDetail", order);
    }

    [HttpGet("Inventory")]
    public async Task<IActionResult> Inventory(string? search, string? brand, string? category, string? stockStatus, int? variantId, int? productId, string? view, int page = 1)
    {
        if (view == "audit")
            return Screen("InventoryHistory", new AdminTablePage<AdminStockAuditLogDto>(await admin.GetStockAuditLogsAsync(variantId, search), page));
        await LoadCatalogFilters();
        var variants = await admin.GetInventoryVariantsAsync(search, brand, category, stockStatus ?? "active", productId, variantId: variantId);
        ViewBag.AvailableUnits = variants.Sum(variant => (long)variant.AvailableStock);
        return Screen("Inventory", new AdminTablePage<AdminInventoryVariantDto>(variants, page));
    }

    [HttpGet("Catalog")]
    public async Task<IActionResult> Catalog(string? search, string? brand, string? category, string? status, int page = 1)
    {
        await LoadCatalogFilters();
        var products = await admin.GetCatalogProductsAsync(search, brand, category);
        var filtered = products.Where(product => status switch
        {
            "published_active" => product.PublicationStatus == "Published" && product.IsActive,
            "published_inactive" => product.PublicationStatus == "Published" && !product.IsActive,
            "drafts" => product.PublicationStatus == "Draft",
            _ => true
        }).ToArray();
        return Screen("Catalog", new AdminTablePage<AdminCatalogItemDto>(filtered, page));
    }

    private async Task LoadCatalogFilters()
    {
        ViewBag.Brands = await admin.QueryAsync("dbo.sp_AdminBrands");
        ViewBag.Categories = await admin.QueryAsync("dbo.sp_AdminCategories");
    }

    [Authorize(Roles = "Admin"), HttpGet("CatalogItem")]
    public async Task<IActionResult> CatalogItem(int id = 0)
    {
        var product = id > 0 ? await admin.GetProductCompleteAsync(id) : new AdminProductCompleteDto { PublicationStatus = "Draft", IsActive = true };
        if (product is null) return NotFound();
        await LoadCatalogFilters();
        ViewBag.ExistingProducts = (await admin.GetCatalogProductsAsync())
            .Select(row => new { row.Id, row.BrandId, row.CategoryId, row.Name }).ToArray();
        return Screen("CatalogItem", product);
    }

    [Authorize(Roles = "Admin"), HttpGet("Users")]
    public async Task<IActionResult> Users(string? role, string? search, int page = 1)
    {
        var users = await admin.GetUsersAsync();
        var filtered = users.Where(user =>
            (string.IsNullOrWhiteSpace(role) || string.Equals(user.Role, role, StringComparison.OrdinalIgnoreCase)) &&
            (string.IsNullOrWhiteSpace(search) || $"{user.FullName} {user.Email} {user.PhoneNumber}".Contains(search, StringComparison.OrdinalIgnoreCase)))
            .ToArray();
        return Screen("Users", new AdminTablePage<AdminUserListItemDto>(filtered, page));
    }

    [Authorize(Roles = "Admin"), HttpGet("Payments")]
    public async Task<IActionResult> Payments() => Screen("Payments", await admin.QueryAsync("dbo.sp_AdminPayments", new SqlParameter("@Limit", 200)));

    [Authorize(Roles = "Admin"), HttpGet("Reports")]
    public async Task<IActionResult> Reports(DateTime? start, DateTime? end, string? export, string view = "item", string metric = "units", string? preset = null)
    {
        var today = DateTime.Today;
        var presetStart = preset switch
        {
            "today" => today,
            "week" => today.AddDays(-((int)today.DayOfWeek + 6) % 7),
            "month" => new DateTime(today.Year, today.Month, 1),
            "30days" => today.AddDays(-29),
            _ => (DateTime?)null
        };
        var last = (presetStart.HasValue ? today : end ?? today).Date;
        var first = (presetStart ?? start ?? last.AddDays(-Math.Min(29, (last - DateTime.MinValue).Days))).Date;
        ViewBag.Preset = presetStart.HasValue ? preset : start.HasValue || end.HasValue ? "custom" : "30days";
        if (!ModelState.IsValid || first > last || last == DateTime.MaxValue.Date)
            return BadRequest("Enter a valid start and end date.");
        var exclusiveEnd = last.AddDays(1);
        var report = new ReportData(first, last, await admin.GetDailySalesAsync(first, exclusiveEnd),
            await admin.GetInventoryReportAsync(), await admin.GetSalesPerformanceAsync(first, exclusiveEnd),
            await admin.GetSalesByBrandAndCategoryAsync(first, exclusiveEnd));
        if (export == "csv")
        {
            var csv = new StringBuilder("Date,Completed payments,Revenue\r\n");
            foreach (var row in report.Daily)
                csv.AppendLine(FormattableString.Invariant($"{row.SalesDate:yyyy-MM-dd},{row.PaymentCount},{row.Revenue:F2}"));
            return File(Encoding.UTF8.GetBytes(csv.ToString()), "text/csv", $"sales-{first:yyyyMMdd}-{last:yyyyMMdd}.csv");
        }
        ViewBag.View = view is "brand" or "category" ? view : "item";
        ViewBag.Metric = metric is "revenue" or "orders" ? metric : "units";
        return Screen("Reports", report);
    }
}
