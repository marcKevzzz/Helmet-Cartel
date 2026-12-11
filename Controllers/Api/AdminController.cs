using System;
using System.Collections.Generic;
using Microsoft.Data.SqlClient;
using System.Globalization;
using System.IO;
using System.Threading.Tasks;
using HelmetCartelOrderingAndManagementSys.Constants;
using HelmetCartelOrderingAndManagementSys.Hubs;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Repositories;
using HelmetCartelOrderingAndManagementSys.Services;

using Microsoft.AspNetCore.Authorization;
using System.Security.Claims;
using Microsoft.AspNetCore.Mvc;
namespace HelmetCartelOrderingAndManagementSys.Controllers.Api
{
    [Route("api/v1/admin")]
    [Authorize(Roles="Staff,Admin")]
    public class AdminController(AdminDataRepository data, HelmetCartel.Data.ProcedureDb procedures, IInventoryService inventory, AuthService auth, IOrderRepository orders, OrderNotifications notifications) : StoreApiController
    {

        private Task<IActionResult> Rows(string procedure, params SqlParameter[] args)
        {
            return Run(procedure, args);
        }

        private async Task<IActionResult> Run(string procedure, SqlParameter[] args)
        {
            try { return Ok(ApiResponse<object>.Ok(await procedures.RowsAsync(procedure, args).ConfigureAwait(false))); }
            catch (SqlException e) { return BadRequest(e.Message); }
        }

        private static SqlParameter P(string name, object value) => AdminDataRepository.Param(name, value);
        private int ActorId => ActorUserId;

        [HttpGet, Route("dashboard")]
        public Task<IActionResult> Dashboard() => Rows("dbo.sp_AdminDashboard",
            P("@IncludeRevenue", string.Equals(User.FindFirstValue(ClaimTypes.Role),
                AppConstants.Roles.Admin, StringComparison.Ordinal)));

        [HttpGet, Route("dashboard/activity")]
        public async Task<IActionResult> RecentActivity(int limit = 8, int offset = 0)
        {
            try { return Ok(ApiResponse<object>.Ok(await data.GetRecentActivityAsync(limit, offset))); }
            catch (SqlException e) when (e.Number == -2)
            {
                return StatusCode(StatusCodes.Status503ServiceUnavailable, "Recent activity is temporarily unavailable.");
            }
            catch (SqlException e) { return BadRequest(e.Message); }
        }

        [HttpGet, Route("global-search")]
        public async Task<IActionResult> GlobalSearch(string q = null)
        {
            if (string.IsNullOrWhiteSpace(q)) return Ok(ApiResponse<object>.Ok(new List<AdminGlobalSearchResultDto>()));
            var results = await data.GlobalSearchAsync(q, 8).ConfigureAwait(false);
            return Ok(ApiResponse<object>.Ok(results));
        }

        [HttpGet, Route("sellable-variants")]
        public async Task<IActionResult> SellableVariants(string search = null, string brand = null, string category = null)
        {
            var result = await Rows("dbo.sp_AdminSellableVariants", P("@Search", search), P("@Brand", brand), P("@Category", category));
            return result is OkObjectResult ok ? new JsonResult(ok.Value, PosJson) : result;
        }

        private static readonly System.Text.Json.JsonSerializerOptions PosJson = new(System.Text.Json.JsonSerializerDefaults.Web)
        {
            DictionaryKeyPolicy = System.Text.Json.JsonNamingPolicy.CamelCase
        };

        [HttpGet, Route("orders")]
        public Task<IActionResult> Orders(string search = null, string status = null, string source = null) =>
            Rows("dbo.sp_AdminOrders", P("@Search", search), P("@Status", status), P("@Source", source), P("@Limit", 100));

        [HttpGet, Route("reports/daily-orders")]
        public async Task<IActionResult> GetDailyOrders(string date = null)
        {
            if (string.IsNullOrWhiteSpace(date) || !DateTime.TryParse(date, CultureInfo.InvariantCulture, DateTimeStyles.None, out var dt))
            {
                return Ok(ApiResponse<List<AdminOrderListItemDto>>.Ok(new List<AdminOrderListItemDto>()));
            }

            var orders = await data.GetDailySettledOrdersAsync(dt.Date).ConfigureAwait(false);
            return Ok(ApiResponse<List<AdminOrderListItemDto>>.Ok(orders));
        }

        [HttpGet, Route("reports/brand-inventory")]
        public async Task<IActionResult> GetBrandInventory(string brand = null)
        {
            var details = await data.GetBrandInventoryDetailsAsync().ConfigureAwait(false);
            if (!string.IsNullOrWhiteSpace(brand))
            {
                details = details.FindAll(d => string.Equals(d.Brand, brand, StringComparison.OrdinalIgnoreCase));
            }
            return Ok(ApiResponse<List<AdminBrandInventoryDetailDto>>.Ok(details));
        }

        [HttpPut, Route("orders/{id:int}/status")]
        public async Task<IActionResult> SetOrderStatus(int id, UpdateOrderStatusDto request)
        {
            if (request == null || string.IsNullOrWhiteSpace(request.Status)) return BadRequest("Status is required.");
            var result = await Run("dbo.sp_AdminUpdateOrderStatus", new[] {
                P("@OrderId", id),
                P("@NewStatus", request.Status),
                P("@Notes", request.Notes),
                P("@Courier", request.Courier),
                P("@TrackingNumber", request.TrackingNumber)
            }).ConfigureAwait(false);
            if (result is OkObjectResult)
            {
                try
                {
                    var order = await orders.GetOrderByIdAsync(id).ConfigureAwait(false);
                    await notifications.PublishAsync(order, AppConstants.StockAuditChangeType.OnlineSale).ConfigureAwait(false);
                }
                catch (Exception ex) { System.Diagnostics.Trace.TraceWarning($"Committed order notification failed: {ex}"); }
            }
            return result;
        }

        [HttpPost, Route("orders/{id:int}/dispatch")]
        public async Task<IActionResult> DispatchOrder(int id, DispatchOrderRequestDto request)
        {
            if (request == null || string.IsNullOrWhiteSpace(request.Courier) || string.IsNullOrWhiteSpace(request.TrackingNumber))
                return BadRequest("Courier and Tracking Number are required for dispatch.");

            var result = await Run("dbo.sp_AdminUpdateOrderStatus", new[] {
                P("@OrderId", id),
                P("@NewStatus", AppConstants.OrderStatus.Shipped),
                P("@Notes", request.Notes),
                P("@Courier", request.Courier),
                P("@TrackingNumber", request.TrackingNumber)
            }).ConfigureAwait(false);

            if (result is OkObjectResult)
            {
                try
                {
                    var order = await orders.GetOrderByIdAsync(id).ConfigureAwait(false);
                    await notifications.PublishAsync(order, AppConstants.StockAuditChangeType.OnlineSale).ConfigureAwait(false);
                }
                catch (Exception ex) { System.Diagnostics.Trace.TraceWarning($"Committed order notification failed: {ex}"); }
            }
            return result;
        }

        [HttpGet, Route("inventory/{variantId:int}/history")]
        public Task<IActionResult> StockHistory(int variantId) =>
            Rows("dbo.sp_AdminStockHistory", P("@VariantId", variantId), P("@Limit", 50));

        [HttpPost, Route("inventory/adjust")]
        public async Task<IActionResult> AdjustStock(AdminStockAdjustmentDto request)
        {
            if (request == null || request.VariantId <= 0 || request.QuantityChanged == 0 || string.IsNullOrWhiteSpace(request.Notes))
                return BadRequest("Variant, nonzero change, and reason are required.");
            try
            {
                var stock = await data.AdjustStockAsync(request.VariantId, request.QuantityChanged, ActorId,
                    request.ReferenceNumber, request.Notes).ConfigureAwait(false);
                try
                {
                    var item = await inventory.GetStockByVariantAsync(request.VariantId).ConfigureAwait(false);
                    InventoryHub.BroadcastStockUpdate(request.VariantId, item?.SKU ?? string.Empty, stock,
                        item?.IsLowStock ?? false, AppConstants.StockAuditChangeType.Adjustment);
                    if (item?.IsLowStock == true)
                        InventoryHub.BroadcastLowStockAlert(item.InventoryId, item.SKU, stock,
                            stock == 0 ? "CRITICAL_ZERO" : "LOW_STOCK");
                }
                catch (Exception ex) { System.Diagnostics.Trace.TraceWarning($"Committed stock notification failed: {ex}"); }
                return Ok(ApiResponse<object>.Ok(new { newStock = stock }));
            }
            catch (SqlException e) { return BadRequest(e.Message); }
        }

        [HttpGet, Route("catalog/products"), Authorize(Roles="Admin")]
        public Task<IActionResult> Products(string search = null) => Rows("dbo.sp_AdminCatalogProducts", P("@Search", search));
        [HttpGet, Route("catalog/categories"), Authorize(Roles="Admin")]
        public Task<IActionResult> Categories() => Rows("dbo.sp_AdminCategories");
        [HttpGet, Route("catalog/brands"), Authorize(Roles="Admin")]
        public Task<IActionResult> Brands() => Rows("dbo.sp_AdminBrands");
        [HttpGet, Route("catalog/{id:int}/colors"), Authorize(Roles="Admin")]
        public Task<IActionResult> Colors(int id) => Rows("dbo.sp_AdminColors", P("@ProductId", id));
        [HttpGet, Route("catalog/{id:int}/variants"), Authorize(Roles="Admin")]
        public Task<IActionResult> Variants(int id) => Rows("dbo.sp_AdminVariants", P("@ProductId", id));
        [HttpGet, Route("catalog/{id:int}/gallery"), Authorize(Roles="Admin")]
        public Task<IActionResult> Gallery(int id) => Rows("dbo.sp_AdminGallery", P("@ProductId", id));
        [HttpGet, Route("catalog/{id:int}/specifications"), Authorize(Roles="Admin")]
        public Task<IActionResult> Specifications(int id) => Rows("dbo.sp_AdminSpecifications", P("@ProductId", id));

        [HttpGet, Route("catalog/{id:int}/complete"), Authorize(Roles="Admin")]
        public async Task<IActionResult> GetProductComplete(int id)
        {
            var p = await data.GetProductCompleteAsync(id).ConfigureAwait(false);
            if (p == null) return NotFound();
            return Ok(ApiResponse<AdminProductCompleteDto>.Ok(p));
        }

        [HttpPost, Route("catalog/{id:int}/specifications-batch"), Authorize(Roles="Admin")]
        public async Task<IActionResult> SaveSpecificationsBatch(int id, [FromBody] System.Text.Json.JsonElement payload)
        {
            try
            {
                string json = payload.GetRawText();
                await data.SaveProductSpecificationsAsync(id, json).ConfigureAwait(false);
                return Ok(ApiResponse<object>.Ok(new { success = true }));
            }
            catch (Exception ex)
            {
                return BadRequest(ex.Message);
            }
        }

        [HttpGet, Route("catalog/check-duplicate"), Authorize(Roles="Admin")]
        public async Task<IActionResult> CheckDuplicate([FromQuery] int brandId, [FromQuery] int categoryId, [FromQuery] string name, [FromQuery] int productId = 0)
        {
            var isDuplicate = await data.IsDuplicateProductAsync(productId, brandId, categoryId, name).ConfigureAwait(false);
            return Ok(ApiResponse<object>.Ok(new { isDuplicate }));
        }

        [HttpPost, Route("catalog/products"), Authorize(Roles="Admin")]
        public Task<IActionResult> SaveProduct(AdminProductDto d)
        {
            if (d == null) return Task.FromResult<IActionResult>(BadRequest("Product is required."));
            return Rows("dbo.sp_AdminSaveProduct", 
                P("@Id", d.Id), 
                P("@CategoryId", d.CategoryId), 
                P("@BrandId", d.BrandId),
                P("@Name", d.Name), 
                P("@Slug", d.Slug), 
                P("@Description", d.Description), 
                P("@BasePrice", d.BasePrice), 
                P("@DiscountPercentage", d.DiscountPercentage),
                P("@DiscountType", d.DiscountType ?? "Percentage"),
                P("@DiscountAmount", d.DiscountAmount),
                P("@DiscountStartDate", (object)d.DiscountStartDate ?? DBNull.Value),
                P("@DiscountEndDate", (object)d.DiscountEndDate ?? DBNull.Value),
                P("@MainImageUrl", d.MainImageUrl), 
                P("@IsActive", d.IsActive),
                P("@PublicationStatus", (object)d.PublicationStatus ?? (d.IsActive ? "Published" : "Draft")));
        }

        [HttpDelete, Route("catalog/products/{id:int}"), Authorize(Roles="Admin")]
        public async Task<IActionResult> DeleteProduct(int id)
        {
            var res = await data.DeleteProductAsync(id).ConfigureAwait(false);
            if (!res.Success) return BadRequest(res.Message);
            return Ok(ApiResponse<object>.Ok(new { status = res.Status, message = res.Message }));
        }

        [HttpPost, Route("catalog/categories"), Authorize(Roles="Admin")]
        public Task<IActionResult> SaveCategory(AdminCategoryDto d)
        {
            if (d == null) return Task.FromResult<IActionResult>(BadRequest("Category is required."));
            return Rows("dbo.sp_AdminSaveCategory", P("@Id", d.Id), P("@Name", d.Name), P("@Slug", d.Slug),
                P("@Description", d.Description), P("@DisplayOrder", d.DisplayOrder), P("@IsActive", d.IsActive));
        }

        [HttpPost, Route("catalog/brands"), Authorize(Roles="Admin")]
        public Task<IActionResult> SaveBrand(AdminBrandDto d)
        {
            if (d == null) return Task.FromResult<IActionResult>(BadRequest("Brand is required."));
            return Rows("dbo.sp_AdminSaveBrand", P("@Id", d.Id), P("@Name", d.Name), P("@LogoUrl", d.LogoUrl),
                P("@Website", d.Website), P("@IsActive", d.IsActive));
        }

        [HttpPost, Route("catalog/colors"), Authorize(Roles="Admin")]
        public Task<IActionResult> SaveColor(AdminColorDto d)
        {
            if (d == null || (d.ColorType == AppConstants.ColorTypes.LinearGradient && (d.Stops == null || d.Stops.Count < 2 || d.Stops.Count > 4)))
                return Task.FromResult<IActionResult>(BadRequest("Gradient needs 2–4 stops."));
            var s = d.Stops ?? new List<string>();
            return Rows("dbo.sp_AdminSaveColor", P("@Id", d.Id), P("@ProductId", d.ProductId), P("@Color", d.Color),
                P("@ColorType", d.ColorType), P("@SolidHex", d.SolidHex), P("@GradientAngle", d.GradientAngle),
                P("@Stop1", s.Count > 0 ? s[0] : null), P("@Stop2", s.Count > 1 ? s[1] : null),
                P("@Stop3", s.Count > 2 ? s[2] : null), P("@Stop4", s.Count > 3 ? s[3] : null));
        }

        [HttpPost, Route("catalog/variants"), Authorize(Roles="Admin")]
        public Task<IActionResult> SaveVariant(AdminVariantDto d)
        {
            if (d == null) return Task.FromResult<IActionResult>(BadRequest("Variant is required."));
            string size = NormalizeVariantSize(d.Size);
            return Rows("dbo.sp_AdminSaveVariant", P("@Id", d.Id), P("@ProductColorId", d.ProductColorId), P("@SKU", d.SKU),
                P("@Size", size), P("@PriceAdjustment", d.PriceAdjustment), P("@ReorderPoint", d.ReorderPoint), P("@IsActive", d.IsActive));
        }

        private static string NormalizeVariantSize(string size)
        {
            if (string.IsNullOrWhiteSpace(size)) return size;
            string trimmed = size.Trim();
            if (string.Equals(trimmed, "XXL", StringComparison.OrdinalIgnoreCase)) return "2XL";
            if (string.Equals(trimmed, "XXXL", StringComparison.OrdinalIgnoreCase)) return "3XL";
            if (string.Equals(trimmed, "XXXXL", StringComparison.OrdinalIgnoreCase)) return "4XL";
            return trimmed;
        }

        [HttpPost, Route("inventory/variants/{id:int}/toggle-active")]
        public async Task<IActionResult> ToggleVariantActive(int id)
        {
            var newStatus = await data.ToggleVariantActiveAsync(id).ConfigureAwait(false);
            try
            {
                await Hubs.InventoryHub.VariantChanged(id, newStatus);
            }
            catch { }
            return Ok(ApiResponse<object>.Ok(new { variantId = id, isActive = newStatus }));
        }

        [HttpPost, Route("catalog/gallery"), Authorize(Roles="Admin")]
        public Task<IActionResult> SaveGallery(AdminGalleryDto d)
        {
            if (d == null) return Task.FromResult<IActionResult>(BadRequest("Gallery image is required."));
            return Rows("dbo.sp_AdminSaveGallery", P("@Id", d.Id), P("@ProductId", d.ProductId), P("@ImageUrl", d.ImageUrl),
                P("@AltText", d.AltText), P("@DisplayOrder", d.DisplayOrder), P("@IsActive", d.IsActive));
        }

        [HttpPost, Route("catalog/specifications"), Authorize(Roles="Admin")]
        public Task<IActionResult> SaveSpecification(AdminSpecificationDto d)
        {
            if (d == null) return Task.FromResult<IActionResult>(BadRequest("Specification is required."));
            return Rows("dbo.sp_UpsertProductSpecificationValue", P("@ProductId", d.ProductId),
                P("@SpecificationKey", d.SpecificationKey), P("@SpecificationValue", d.SpecificationValue));
        }

        [HttpPost, Route("catalog/upload"), Authorize(Roles="Admin")]
        public async Task<IActionResult> UploadImage()
        {
            var file = (await Request.ReadFormAsync()).Files["image"];
            if (file == null || file.Length <= 0 || file.Length > 5 * 1024 * 1024)
                return BadRequest("Choose an image up to 5 MB.");
            byte[] bytes;
            using (var buffer = new MemoryStream())
            {
                await file.CopyToAsync(buffer).ConfigureAwait(false);
                bytes = buffer.ToArray();
            }
            var saved = ImageUploadHelper.SaveImageBytes(bytes, file.FileName,
                Request.Form["brand"], file.ContentType);
            if (!saved.Success) return BadRequest(saved.ErrorMessage);
            return Ok(ApiResponse<object>.Ok(new { imageUrl = saved.FilePath }));
        }

        [HttpGet, Route("reports/sales"), Authorize(Roles="Admin")]
        public Task<IActionResult> Sales(DateTime startDate, DateTime endDate) =>
            Rows("dbo.sp_AdminSalesReport", P("@StartDate", startDate), P("@EndDate", endDate));
        [HttpGet, Route("reports/daily"), Authorize(Roles="Admin")]
        public Task<IActionResult> SalesDaily(DateTime startDate, DateTime endDate) =>
            Rows("dbo.sp_AdminSalesDaily", P("@StartDate", startDate), P("@EndDate", endDate));
        [HttpGet, Route("reports/inventory"), Authorize(Roles="Admin")]
        public Task<IActionResult> InventoryReport() => Rows("dbo.sp_AdminInventoryReport");

        [HttpGet, Route("users"), Authorize(Roles="Admin")]
        public Task<IActionResult> Users() => Rows("dbo.sp_AdminUsers", P("@Limit", 200));
        [HttpPost, Route("users"), Authorize(Roles="Admin")]
        public async Task<IActionResult> CreateUser(AdminUserDto d)
        {
            if (d == null || !d.IsActive) return BadRequest("Create an active account, then deactivate it if needed.");
            try { return Ok(ApiResponse<object>.Ok(await auth.CreateManagedUserAsync(d).ConfigureAwait(false))); }
            catch (Exception e) when (e is ArgumentException || e is InvalidOperationException) { return BadRequest(e.Message); }
        }
        [HttpPut, Route("users/{id:int}"), Authorize(Roles="Admin")]
        public Task<IActionResult> UpdateUser(int id, AdminUserDto d)
        {
            if (d == null) return Task.FromResult<IActionResult>(BadRequest("User is required."));
            return Rows("dbo.sp_AdminUpdateUser", P("@UserId", id), P("@FirstName", d.FirstName),
                P("@LastName", d.LastName), P("@PhoneNumber", d.PhoneNumber), P("@RoleName", d.Role),
                P("@IsActive", d.IsActive), P("@ActorUserId", ActorId));
        }

        [HttpGet, Route("reviews"), Authorize(Roles="Admin")]
        public Task<IActionResult> Reviews() => Rows("dbo.sp_AdminReviews", P("@Limit", 100));
        [HttpPut, Route("reviews/{id:int}/visibility"), Authorize(Roles="Admin")]
        public Task<IActionResult> ReviewVisibility(int id, AdminReviewDto d)
        {
            if (d == null) return Task.FromResult<IActionResult>(BadRequest("Visibility is required."));
            return Rows("dbo.sp_AdminModerateReview", P("@ReviewId", id), P("@IsHidden", d.IsHidden));
        }

        [HttpGet, Route("payments"), Authorize(Roles="Admin")]
        public Task<IActionResult> Payments() => Rows("dbo.sp_AdminPayments", P("@Limit", 100));
        [HttpGet, Route("webhooks"), Authorize(Roles="Admin")]
        public Task<IActionResult> Webhooks() => Rows("dbo.sp_AdminWebhookEvents", P("@Limit", 100));
    }
}
