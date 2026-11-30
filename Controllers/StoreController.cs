using Microsoft.EntityFrameworkCore;
using HelmetCartel.Data;
using System.Security.Claims;
using HelmetCartel.Storefront;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Repositories;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using Microsoft.AspNetCore.Mvc;

namespace HelmetCartel.Controllers;

[Route("Store/[action]")]
[Route("Pages/[action].aspx")]
[Route("Pages/Storefront/[action]/[action].aspx")]
public class StoreController(IProductRepository products, IReviewRepository reviews, ProcedureDb database) : Controller
{
    [HttpGet("/")]
    [HttpGet("/Default.aspx")]
    public async Task<IActionResult> Index()
    {
        var stats = (await database.Database.SqlQuery<StorefrontStats>(
            $"EXEC dbo.sp_GetStorefrontStats").ToListAsync(HttpContext.RequestAborted)).SingleOrDefault();
        return View(new StoreHome(await products.GetNewArrivalsAsync(), await products.GetTopSellingAsync(),
            await reviews.GetTopCustomerReviewsAsync(12), stats?.TotalBrands ?? 0,
            stats?.TotalProducts ?? 0, stats?.CompletedOrders ?? 0));
    }

    [HttpGet]
    public async Task<IActionResult> Shop([FromQuery] ProductFilterParams filter, string q, string sort)
    {
        filter.Page = Math.Clamp(filter.Page, 1, int.MaxValue / 9);
        filter.PageSize = 9;
        filter.Search = q ?? filter.Search;
        if (filter.Search?.Length > 200) filter.Search = filter.Search[..200];
        filter.SortBy = (filter.SortBy ?? sort)?.ToLowerInvariant() switch {
            "price_asc" or "price_desc" or "newest" or "rating" or "top_selling" => (filter.SortBy ?? sort).ToLowerInvariant(),
            _ => "popular"
        };
        filter.OnSale = Request.Query["onSale"] == "1" || filter.OnSale;
        filter.Brand = Options("brand");
        filter.Colors = Options("color");
        filter.Sizes = Options("size");
        if (filter.MinPrice < 0) filter.MinPrice = null;
        if (filter.MaxPrice < 0) filter.MaxPrice = null;
        if (filter.MinPrice > filter.MaxPrice) (filter.MinPrice, filter.MaxPrice) = (filter.MaxPrice, filter.MinPrice);

        var page = await products.GetProductsAsync(filter);
        if (page.TotalPages > 0 && filter.Page > page.TotalPages)
        {
            filter.Page = page.TotalPages;
            page = await products.GetProductsAsync(filter);
        }

        return View(new StoreCatalog(filter, page, await products.GetCategoriesAsync(), await products.GetBrandsAsync()));
    }

    private string Options(string key)
    {
        var values = Request.Query[key].SelectMany(v => (v ?? "").Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            .Where(v => !v.Equals("all", StringComparison.OrdinalIgnoreCase)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        if (key == "size" && values.Any(v => v.Equals("2XL", StringComparison.OrdinalIgnoreCase) || v.Equals("XXL", StringComparison.OrdinalIgnoreCase))) {
            values.Add("XXL");
            values.Add("2XL");
        }
        return values.Count == 0 ? null : string.Join(",", values.Distinct(StringComparer.OrdinalIgnoreCase));
    }

    [HttpGet]
    public async Task<IActionResult> ProductDetail(string slug, int id)
    {
        var product = string.IsNullOrWhiteSpace(slug)
            ? await products.GetProductByIdAsync(id) : await products.GetProductBySlugAsync(slug);
        if (product == null || !string.Equals(product.PublicationStatus, "Published", StringComparison.OrdinalIgnoreCase)) return NotFound();
        int? userId = int.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier), out var current) ? current : null;
        return View(new StoreDetail(product, await products.GetProductSpecificationsAsync(product.Id),
            await products.GetRelatedProductsAsync(product.Id), await reviews.GetProductReviewsAsync(product.Id, false, userId)));
    }

    [HttpGet] public IActionResult Cart() => View();
    [HttpGet] public IActionResult Checkout() => View();
    [HttpGet] public IActionResult Favorites() => View();
    [HttpGet] public IActionResult Profile() => View();
    [HttpGet] public IActionResult TrackOrder() => View();
}

public sealed class StorefrontStats
{
    public int TotalBrands { get; init; }
    public int TotalProducts { get; init; }
    public int CompletedOrders { get; init; }
}
