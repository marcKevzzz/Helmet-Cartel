using System;
using System.Net;
using Microsoft.Data.SqlClient;
using System.Threading.Tasks;
using HelmetCartelOrderingAndManagementSys.Constants;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Repositories;

using Microsoft.AspNetCore.Authorization;
using System.Security.Claims;
using Microsoft.AspNetCore.Mvc;
namespace HelmetCartelOrderingAndManagementSys.Controllers.Api
{
    [Route("api/v1/shopping")]
    public sealed class ShoppingController(ShoppingRepository shopping) : StoreApiController
    {

        // Require explicit bearer credentials: cookie-only mutations would allow CSRF.
        private Task<int?> UserIdAsync() => Task.FromResult<int?>(User.Identity?.IsAuthenticated == true ? ActorUserId : null);

        [HttpGet, Route("")]
        public async Task<IActionResult> Get()
        {
            var userId = await UserIdAsync().ConfigureAwait(false);
            if (!userId.HasValue) return Unauthorized();
            return Ok(ApiResponse<ShoppingStateDto>.Ok(await shopping.GetAsync(userId.Value).ConfigureAwait(false)));
        }

        [HttpPost, Route("cart")]
        public Task<IActionResult> Add(CartChangeDto request)
        {
            if (request == null || !request.Quantity.HasValue || request.Quantity <= 0 || !ModelState.IsValid)
                return Task.FromResult<IActionResult>(BadRequest("Valid variant and quantity are required."));
            return Change(AppConstants.Shopping.AddCart, request.VariantId, request.Quantity, true);
        }

        [HttpPost, Route("import")]
        public async Task<IActionResult> Import(ShoppingImportDto request)
        {
            if (request == null || request.Cart == null || request.Favorites == null ||
                request.Cart.Count > 500 || request.Favorites.Count > 500 || !ModelState.IsValid)
                return BadRequest("Invalid saved shopping items.");
            var userId = await UserIdAsync().ConfigureAwait(false);
            if (!userId.HasValue) return Unauthorized();
            return Ok(ApiResponse<ShoppingStateDto>.Ok(await shopping.ImportAsync(userId.Value, request).ConfigureAwait(false)));
        }

        [HttpPut, Route("cart")]
        public Task<IActionResult> Set(CartChangeDto request)
        {
            if (request == null || !ModelState.IsValid || (!request.Quantity.HasValue && !request.IsSelected.HasValue))
                return Task.FromResult<IActionResult>(BadRequest("Valid cart change is required."));
            return Change(AppConstants.Shopping.SetCart, request.VariantId, request.Quantity, request.IsSelected);
        }

        [HttpDelete, Route("cart/{id:int}")]
        public Task<IActionResult> Remove(int id) { return Change(AppConstants.Shopping.RemoveCart, id); }
        [HttpDelete, Route("cart")]
        public Task<IActionResult> ClearCart() { return Change(AppConstants.Shopping.ClearCart); }
        [HttpPut, Route("cart/selection/{selected:bool}")]
        public Task<IActionResult> SelectAll(bool selected) { return Change(AppConstants.Shopping.SelectCart, selected: selected); }
        [HttpPut, Route("favorites/{id:int}")]
        public Task<IActionResult> SaveFavorite(int id) { return Change(AppConstants.Shopping.SaveFavorite, id); }
        [HttpDelete, Route("favorites/{id:int}")]
        public Task<IActionResult> RemoveFavorite(int id) { return Change(AppConstants.Shopping.RemoveFavorite, id); }
        [HttpDelete, Route("favorites")]
        public Task<IActionResult> ClearFavorites() { return Change(AppConstants.Shopping.ClearFavorites); }

        private async Task<IActionResult> Change(string operation, int? id = null, int? quantity = null, bool? selected = null)
        {
            if (id.HasValue && id <= 0) return BadRequest("Invalid item identifier.");
            var userId = await UserIdAsync().ConfigureAwait(false);
            if (!userId.HasValue) return Unauthorized();
            try
            {
                var state = await shopping.ChangeAsync(userId.Value, operation, id, quantity, selected).ConfigureAwait(false);
                return Ok(ApiResponse<ShoppingStateDto>.Ok(state));
            }
            catch (SqlException ex) when (ex.Number == 53048)
            {
                return StatusCode((int)HttpStatusCode.Conflict, ApiResponse<ShoppingStateDto>.Fail(ex.Message, AppConstants.ErrorCodes.InsufficientStock));
            }
        }
    }
}
