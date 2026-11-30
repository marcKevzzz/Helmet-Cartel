using System.Threading.Tasks;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Repositories;
using HelmetCartelOrderingAndManagementSys.Services;

using Microsoft.AspNetCore.Authorization;
using System.Security.Claims;
using Microsoft.AspNetCore.Mvc;
namespace HelmetCartelOrderingAndManagementSys.Controllers.Api
{
    [Route("api/v1/inventory")]
    [Authorize(Roles="Staff,Admin")]
    public class InventoryController(IInventoryService inventoryService) : StoreApiController
    {

        [HttpGet]
        [Route("")]
        public async Task<IActionResult> GetInventory([FromQuery] bool lowStockOnly = false, [FromQuery] string search = null)
        {
            var list = await inventoryService.GetCurrentStockLevelsAsync(lowStockOnly, search).ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<InventoryStatusDto>>.Ok(list));
        }

        [HttpGet]
        [Route("variant/{variantId:int}")]
        public async Task<IActionResult> GetStockByVariant(int variantId)
        {
            var status = await inventoryService.GetStockByVariantAsync(variantId).ConfigureAwait(false);
            if (status == null)
            {
                return NotFound();
            }
            return Ok(ApiResponse<InventoryStatusDto>.Ok(status));
        }

        [HttpPost]
        [Route("restock")]
        public async Task<IActionResult> Restock([FromBody] RestockRequestDto request)
        {
            if (request == null)
            {
                return BadRequest("Invalid restock payload.");
            }

            int staffUserId = ActorUserId;

            var response = await inventoryService.RestockInventoryAsync(request, staffUserId).ConfigureAwait(false);
            if (!response.Success)
            {
                return BadRequest(response.Message);
            }

            return Ok(response);
        }
    }
}
