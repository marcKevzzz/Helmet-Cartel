using System.Data;
using System.Text.Json;
using System.Text.RegularExpressions;
using HelmetCartel.Data;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Repositories;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using static HelmetCartelOrderingAndManagementSys.Repositories.AdminDataRepository;

namespace HelmetCartel.Controllers;

public sealed record EditorColor(int Id, string Name, string ColorType, string SolidHex, int GradientAngle, string[] Stops);
public sealed record EditorVariant(int Id, string Color, string Size, string Sku, decimal Price, int InitialStock, int ReorderPoint, bool IsActive);
public sealed record EditorImage(string Url, string Alt);
public sealed record CatalogEdit(int Id, int BrandId, int CategoryId, string Name, string Slug, string Description,
    bool Publish, bool IsActive, decimal BasePrice, string DiscountType, decimal DiscountValue, bool DiscountActive,
    DateTime? DiscountStart, DateTime? DiscountEnd, JsonElement Specifications,
    EditorColor[] Colors, EditorVariant[] Variants, EditorImage[] Gallery, string? MainImage);

[ApiController]
[Authorize(Roles = "Admin")]
[Route("api/v1/admin/catalog/editor")]
public sealed class AdminCatalogEditorController(ProcedureDb db, AdminDataRepository repository,
    ILogger<AdminCatalogEditorController> logger) : ControllerBase
{
    [HttpPost, RequestSizeLimit(48 * 1024 * 1024)]
    public async Task<IActionResult> Save(CatalogEdit edit)
    {
        if (edit.Id < 0 || edit.BrandId <= 0 || edit.CategoryId <= 0 || string.IsNullOrWhiteSpace(edit.Name)
            || edit.Name.Length > 200 || edit.Slug.Length > 220 || !Regex.IsMatch(edit.Slug, "^[a-z0-9]+(-[a-z0-9]+)*$")
            || edit.BasePrice < 0 || edit.DiscountValue < 0 || edit.DiscountStart > edit.DiscountEnd
            || edit.DiscountType is not ("Percentage" or "FixedAmount")
            || (edit.DiscountType == "Percentage" && edit.DiscountValue > 100)
            || edit.Specifications.ValueKind != JsonValueKind.Array || edit.Colors.Length > 50 || edit.Variants.Length > 350
            || edit.Gallery.Length > 12
            || (edit.Publish && (edit.Variants.Length == 0 || string.IsNullOrWhiteSpace(edit.Description)
                || (edit.Gallery.Length == 0 && string.IsNullOrWhiteSpace(edit.MainImage)))))
            return BadRequest(new { message = "Check the model details, variants, pricing, and images." });

        var existing = edit.Id > 0 ? await repository.GetProductCompleteAsync(edit.Id) : null;
        if (edit.Id > 0 && existing == null) return NotFound();
        if (edit.Colors.Any(color => color.Id < 0 || (color.Id > 0 && existing?.Colors.Any(row => row.Id == color.Id) != true))
            || edit.Variants.Any(variant => variant.Id < 0 || (variant.Id > 0 && existing?.Variants.Any(row => row.Id == variant.Id) != true)
                || string.IsNullOrWhiteSpace(variant.Sku) || variant.Price < 0 || variant.ReorderPoint < 0 || variant.InitialStock < 0))
            return BadRequest(new { message = "One or more colors or variants are invalid for this model." });

        var uploaded = new List<string>();
        var committed = false;
        try
        {
            var gallery = edit.Gallery.Select(image => image with { Url = SaveImage(image.Url, uploaded) ?? throw new ArgumentException("A gallery image is missing.") }).ToArray();
            var mainImage = gallery.FirstOrDefault()?.Url ?? SaveImage(edit.MainImage, uploaded);
            await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);
            var id = await SaveId("dbo.sp_AdminSaveProduct",
                Param("@Id", edit.Id), Param("@CategoryId", edit.CategoryId), Param("@BrandId", edit.BrandId),
                Param("@Name", edit.Name.Trim()), Param("@Slug", edit.Slug), Param("@Description", edit.Description),
                Param("@BasePrice", edit.BasePrice),
                Param("@DiscountPercentage", edit.DiscountType == "Percentage" ? (int)edit.DiscountValue : 0),
                Param("@DiscountType", edit.DiscountType), Param("@DiscountAmount", edit.DiscountType == "FixedAmount" ? edit.DiscountValue : 0m),
                Param("@DiscountStartDate", edit.DiscountStart), Param("@DiscountEndDate", edit.DiscountEnd),
                Param("@MainImageUrl", mainImage), Param("@IsActive", edit.Publish && edit.IsActive),
                Param("@PublicationStatus", edit.Publish ? "Published" : "Draft"));
            if (!edit.DiscountActive)
                await db.CatalogProducts.Where(product => product.Id == id)
                    .ExecuteUpdateAsync(update => update.SetProperty(product => product.DiscountIsActive, false));
            await db.RowsAsync("dbo.sp_AdminSaveProductSpecifications", Param("@ProductId", id),
                Param("@SpecsJson", edit.Specifications.GetRawText()));

            var colors = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            foreach (var color in edit.Colors)
            {
                if (string.IsNullOrWhiteSpace(color.Name) || colors.ContainsKey(color.Name))
                    throw new ArgumentException("Each color needs a unique name.");
                colors[color.Name] = await SaveId("dbo.sp_AdminSaveColor",
                    Param("@Id", color.Id), Param("@ProductId", id), Param("@Color", color.Name),
                    Param("@ColorType", color.ColorType), Param("@SolidHex", color.SolidHex), Param("@GradientAngle", color.GradientAngle),
                    Param("@Stop1", color.Stops.ElementAtOrDefault(0)), Param("@Stop2", color.Stops.ElementAtOrDefault(1)),
                    Param("@Stop3", color.Stops.ElementAtOrDefault(2)), Param("@Stop4", color.Stops.ElementAtOrDefault(3)));
            }

            var retained = new HashSet<int>();
            foreach (var variant in edit.Variants)
            {
                if (!colors.TryGetValue(variant.Color, out var colorId))
                    throw new ArgumentException("Choose a saved color for each variant.");
                var occupied = await db.CatalogVariants.Where(row => row.Sku == variant.Sku)
                    .Select(row => row.Id).SingleOrDefaultAsync();
                if (occupied != 0 && occupied != variant.Id)
                    throw new ArgumentException($"SKU {variant.Sku} already belongs to another variant.");
                var size = variant.Size;
                var combination = await db.CatalogVariants.Where(row => row.ProductColorId == colorId && row.Size == size)
                    .Select(row => row.Id).SingleOrDefaultAsync();
                if (combination != 0 && combination != variant.Id)
                    throw new ArgumentException("This color and size already exist. Edit the existing variant.");
                var variantId = await SaveId("dbo.sp_AdminSaveVariant", Param("@Id", variant.Id), Param("@ProductColorId", colorId),
                    Param("@SKU", variant.Sku), Param("@Size", size), Param("@PriceAdjustment", variant.Price - edit.BasePrice),
                    Param("@ReorderPoint", variant.ReorderPoint), Param("@IsActive", variant.IsActive));
                if (!retained.Add(variantId)) throw new ArgumentException("Each variant must be listed once.");
                if (variant.Id == 0 && variant.InitialStock > 0)
                    await db.RowsAsync("dbo.sp_AdminAdjustStock", Param("@VariantId", variantId),
                        Param("@QuantityChanged", variant.InitialStock), Param("@UserId", int.Parse(User.FindFirst(System.Security.Claims.ClaimTypes.NameIdentifier)!.Value)),
                        Param("@ReferenceNumber", "INITIAL_SETUP"), Param("@Notes", "Initial stock entry on catalog creation"),
                        new SqlParameter("@NewStock", SqlDbType.Int) { Direction = ParameterDirection.Output });
            }

            if (existing != null)
                foreach (var variant in existing.Variants.Where(variant => variant.IsActive && !retained.Contains(variant.Id)))
                    await db.RowsAsync("dbo.sp_AdminToggleVariantActive", Param("@VariantId", variant.Id));

            await db.RowsAsync("dbo.sp_AdminClearProductGallery", Param("@ProductId", id));
            for (var i = 0; i < gallery.Length; i++)
                await db.RowsAsync("dbo.sp_AdminAddProductGalleryImage", Param("@ProductId", id),
                    Param("@ImageUrl", gallery[i].Url), Param("@AltText", gallery[i].Alt), Param("@DisplayOrder", i + 1));

            await transaction.CommitAsync();
            committed = true;
            return Ok(new { id });
        }
        catch (ArgumentException error) { return BadRequest(new { message = error.Message }); }
        catch (SqlException error) when (error.Number >= 50000) { return BadRequest(new { message = error.Message }); }
        catch (Exception error)
        {
            logger.LogError(error, "Catalog editor save failed for model {ProductId}", edit.Id);
            return Problem("Changes could not be saved.");
        }
        finally
        {
            if (!committed)
                foreach (var path in uploaded) ImageUploadHelper.DeleteImage(path);
        }
    }

    private async Task<int> SaveId(string procedure, params SqlParameter[] parameters) =>
        Convert.ToInt32((await db.RowsAsync(procedure, parameters)).Single()["Id"]);

    private static string? SaveImage(string? url, List<string> uploaded)
    {
        if (string.IsNullOrWhiteSpace(url)) return null;
        if (url.StartsWith("data:image/", StringComparison.OrdinalIgnoreCase))
        {
            var comma = url.IndexOf(',');
            if (comma < 0 || !url[..comma].EndsWith(";base64", StringComparison.OrdinalIgnoreCase))
                throw new ArgumentException("Choose a JPEG, PNG, WebP or GIF image.");
            var type = url[5..(comma - 7)];
            var extension = type switch { "image/jpeg" => ".jpg", "image/png" => ".png", "image/webp" => ".webp", "image/gif" => ".gif", _ => null };
            if (extension == null) throw new ArgumentException("Choose a JPEG, PNG, WebP or GIF image.");
            byte[] bytes;
            try { bytes = Convert.FromBase64String(url[(comma + 1)..]); }
            catch (FormatException) { throw new ArgumentException("The selected image could not be read."); }
            var result = ImageUploadHelper.SaveImageBytes(bytes, "catalog" + extension, contentType: type);
            if (!result.Success) throw new ArgumentException("The selected image could not be saved.");
            uploaded.Add(result.FilePath);
            return result.FilePath;
        }
        if (url.Length <= 500 && (url.StartsWith("/Content/images/", StringComparison.OrdinalIgnoreCase) ||
            (Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.Scheme == "https"))) return url;
        throw new ArgumentException("Use a catalog image or a valid HTTPS image URL.");
    }
}
