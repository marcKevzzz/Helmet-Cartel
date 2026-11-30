using System;
using System.Linq;
using Microsoft.Data.SqlClient;
using System.Threading.Tasks;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Repositories;
using HelmetCartelOrderingAndManagementSys.Services;
using HelmetCartelOrderingAndManagementSys.Constants;

using Microsoft.AspNetCore.Authorization;
using System.Security.Claims;
using Microsoft.AspNetCore.Mvc;
namespace HelmetCartelOrderingAndManagementSys.Controllers.Api
{
    [Route("api/v1/returns")]
    public class ReturnsController(IReturnRepository returnRepository, IUserRepository users, IOrderRepository orders, AdminDataRepository adminData, OrderNotifications notifications) : StoreApiController
    {

        [HttpPost]
        [Route("")]
        [Authorize(Roles="Customer")]
        public async Task<IActionResult> CreateReturn([FromBody] CreateReturnRequestDto request)
        {
            if (request == null || request.OrderId <= 0 || request.OrderItemId <= 0)
            {
                return BadRequest("OrderId and OrderItemId are required.");
            }

            if (string.IsNullOrWhiteSpace(request.RequestType) || (request.RequestType != "RETURN" && request.RequestType != "EXCHANGE"))
            {
                return BadRequest("RequestType must be RETURN or EXCHANGE.");
            }

            if (string.IsNullOrWhiteSpace(request.Reason))
            {
                return BadRequest("Reason is required.");
            }

            try
            {
                request.UserId = ActorUserId;
                if (await users.GetUserOrderDetailsAsync(request.UserId.Value, request.OrderId, null).ConfigureAwait(false) == null)
                    return NotFound();
                var result = await returnRepository.CreateReturnRequestAsync(request).ConfigureAwait(false);

                if (!result.Success)
                {
                    return Ok(new
                    {
                        success = false,
                        message = result.ErrorMessage ?? "Could not submit return/exchange request."
                    });
                }

                return Ok(new
                {
                    success = true,
                    rmaId = result.RmaId,
                    rmaNumber = result.RmaNumber,
                    message = $"RMA Request {result.RmaNumber} submitted successfully. Our support team will review it shortly."
                });
            }
            catch (Exception ex)
            {
                return InternalServerError(ex);
            }
        }

        [HttpGet]
        [Route("order/{orderId:int}")]
        [Authorize(Roles="Customer")]
        public async Task<IActionResult> GetByOrderId(int orderId)
        {
            if (orderId <= 0) return BadRequest("Invalid Order ID.");

            var userId = ActorUserId;
            if (await users.GetUserOrderDetailsAsync(userId, orderId, null).ConfigureAwait(false) == null)
                return NotFound();

            var items = await returnRepository.GetCustomerReturnRequestsAsync(orderId: orderId).ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<ReturnRequestDto>>.Ok(items));
        }

        [HttpGet]
        [Route("user/{userId:int}")]
        [Authorize(Roles="Customer")]
        public async Task<IActionResult> GetByUserId(int userId)
        {
            if (userId <= 0) return BadRequest("Invalid User ID.");
            if (userId != ActorUserId) return NotFound();

            var items = await returnRepository.GetCustomerReturnRequestsAsync(userId: userId).ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<ReturnRequestDto>>.Ok(items));
        }

        [HttpGet]
        [Route("~/api/v1/admin/returns")]
        [Authorize(Roles="Staff,Admin")]
        public async Task<IActionResult> AdminGetReturns([FromQuery] string status = "ALL", [FromQuery] string search = null)
        {
            var items = await returnRepository.AdminGetReturnRequestsAsync(status, search).ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<AdminReturnRequestDto>>.Ok(items));
        }

        [HttpPost]
        [Route("~/api/v1/admin/returns/{id:int}/process")]
        [Authorize(Roles="Staff,Admin")]
        public async Task<IActionResult> AdminProcessReturn(int id, [FromBody] ProcessReturnRequestDto request)
        {
            if (id <= 0 || request == null || string.IsNullOrWhiteSpace(request.NewStatus))
            {
                return BadRequest("Valid RMA ID and NewStatus are required.");
            }

            int? processedBy = ActorUserId;

            try
            {
                var snapshot = (await returnRepository.AdminGetReturnRequestsAsync().ConfigureAwait(false)).FirstOrDefault(x => x.Id == id);
                var result = await returnRepository.AdminProcessReturnRequestAsync(id, request, processedBy).ConfigureAwait(false);

                if (!result.Success)
                {
                    return Ok(new
                    {
                        success = false,
                        message = result.ErrorMessage ?? "Failed to update return request."
                    });
                }

                if (snapshot != null)
                {
                    var order = await orders.GetOrderByIdAsync(snapshot.OrderId).ConfigureAwait(false);
                    var replacement = request.ExchangeVariantId ?? snapshot.ExchangeVariantId;
                    if (replacement.HasValue && order != null && !order.Items.Any(x => x.VariantId == replacement.Value))
                        order.Items.Add(new OrderItemSummaryDto { VariantId = replacement.Value });
                    await notifications.PublishAsync(order, AppConstants.StockAuditChangeType.Return).ConfigureAwait(false);
                }
                return Ok(new
                {
                    success = true,
                    message = $"RMA #{id} updated to status '{request.NewStatus}' successfully."
                });
            }
            catch (Exception ex)
            {
                return InternalServerError(ex);
            }
        }

        [HttpGet]
        [Route("~/api/v1/admin/returns/{id:int}/replacements")]
        [Authorize(Roles="Staff,Admin")]
        public async Task<IActionResult> GetReplacements(int id)
        {
            var rows = await adminData.QueryAsync(
                "dbo.sp_AdminReturnReplacements", new SqlParameter("@RmaId", id)).ConfigureAwait(false);
            return Ok(ApiResponse<object>.Ok(rows));
        }
    }
}
