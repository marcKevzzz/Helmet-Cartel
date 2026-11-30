using System;
using System.Threading.Tasks;
using HelmetCartelOrderingAndManagementSys.Constants;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Repositories;
using HelmetCartelOrderingAndManagementSys.Services;
using HelmetCartelOrderingAndManagementSys.Hubs;
using Microsoft.Data.SqlClient;

using Microsoft.AspNetCore.Authorization;
using System.Security.Claims;
using Microsoft.AspNetCore.Mvc;
namespace HelmetCartelOrderingAndManagementSys.Controllers.Api
{
    [Route("api/v1/orders")]
    public class OrdersController(IOrderService orderService, IOrderRepository orderRepository, IUserRepository userRepository, AdminDataRepository adminData, OrderNotifications notifications) : StoreApiController
    {

        [HttpPost]
        [Route("")]
        [Authorize(Roles="Customer")]
        public async Task<IActionResult> CreateOnlineOrder([FromBody] CreateOrderRequestDto request)
        {
            if (request == null || request.Items == null || request.Items.Count == 0)
            {
                return BadRequest("Invalid order payload.");
            }

            try
            {
                int userId = ActorUserId;
                var result = await orderService.CreateOnlineOrderAsync(request, userId).ConfigureAwait(false);
                if (!result.Success)
                {
                    return StatusCode((int)System.Net.HttpStatusCode.Conflict, result);
                }

                return Ok(result);
            }
            catch (Exception ex)
            {
                System.Diagnostics.Trace.TraceError($"[CreateOnlineOrder] Exception: {ex}");
                return StatusCode((int)System.Net.HttpStatusCode.InternalServerError,
                    ApiResponse<OrderSummaryDto>.Fail(ex.Message, AppConstants.ErrorCodes.DatabaseError));
            }
        }

        [HttpGet]
        [Route("track/{orderNumber}")]
        [Authorize(Roles="Customer")]
        public async Task<IActionResult> TrackOrder(string orderNumber)
        {
            if (string.IsNullOrWhiteSpace(orderNumber))
            {
                return BadRequest("Order number is required.");
            }

            var order = await userRepository.GetUserOrderDetailsAsync(
                ActorUserId, null, orderNumber.Trim()).ConfigureAwait(false);
            if (order == null)
            {
                return NotFound();
            }

            return Ok(ApiResponse<OrderSummaryDto>.Ok(order));
        }

        [HttpPost]
        [Route("in-store")]
        [Authorize(Roles="Staff,Admin")]
        public async Task<IActionResult> CreateInStorePosOrder([FromBody] CreateOrderRequestDto request)
        {
            if (request == null || request.Items == null || request.Items.Count == 0)
            {
                return BadRequest("Invalid POS order payload.");
            }

            int staffUserId = ActorUserId;

            var result = await orderService.CreateInStorePosOrderAsync(request, staffUserId).ConfigureAwait(false);
            if (!result.Success)
            {
                return StatusCode((int)System.Net.HttpStatusCode.Conflict, result);
            }

            return Ok(result);
        }

        [HttpGet]
        [Route("")]
        [Authorize(Roles="Staff,Admin")]
        public async Task<IActionResult> GetRecentOrders([FromQuery] int limit = 20, [FromQuery] string status = null)
        {
            var list = await orderService.GetRecentOrdersAsync(limit, status).ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<OrderSummaryDto>>.Ok(list));
        }

        [HttpGet]
        [Route("{id:int}")]
        [Authorize(Roles="Staff,Admin")]
        public async Task<IActionResult> GetOrderById(int id)
        {
            var order = await orderService.GetOrderByIdAsync(id).ConfigureAwait(false);
            if (order == null)
            {
                return NotFound();
            }
            return Ok(ApiResponse<OrderSummaryDto>.Ok(order));
        }

        [HttpPut]
        [Route("{id:int}/status")]
        [Authorize(Roles="Staff,Admin")]
        public async Task<IActionResult> UpdateStatus(int id, [FromBody] UpdateOrderStatusDto dto)
        {
            if (dto == null || string.IsNullOrEmpty(dto.Status))
            {
                return BadRequest("Status is required.");
            }

            try
            {
                var rows = await adminData.QueryAsync("dbo.sp_AdminUpdateOrderStatus",
                    new SqlParameter("@OrderId", id), new SqlParameter("@NewStatus", dto.Status),
                    new SqlParameter("@Notes", (object)dto.Notes ?? System.DBNull.Value),
                    new SqlParameter("@Courier", (object)dto.Courier ?? System.DBNull.Value),
                    new SqlParameter("@TrackingNumber", (object)dto.TrackingNumber ?? System.DBNull.Value)).ConfigureAwait(false);
                var order = await orderService.GetOrderByIdAsync(id).ConfigureAwait(false);
                await notifications.PublishAsync(order, AppConstants.StockAuditChangeType.OnlineSale).ConfigureAwait(false);
                return Ok(ApiResponse<object>.Ok(rows));
            }
            catch (SqlException e) { return BadRequest(e.Message); }
        }

        [HttpPost]
        [Route("{id:int}/cancel")]
        [Authorize(Roles="Customer")]
        public async Task<IActionResult> CancelOrder(int id, [FromBody] CancelOrderRequestDto dto)
        {
            int? userId = ActorUserId;
            string userEmail = null;
            if (userId.HasValue)
            {
                var profile = await userRepository.GetUserProfileAsync(userId.Value).ConfigureAwait(false);
                userEmail = profile?.Email;
            }

            var result = await orderRepository.CancelOrderAsync(id, userId, userEmail, dto?.Reason).ConfigureAwait(false);
            if (!result.Success)
            {
                return BadRequest(result.Message ?? "Unable to cancel order.");
            }

            var order = await orderRepository.GetOrderByIdAsync(id).ConfigureAwait(false);
            if (order != null)
            {
                await notifications.PublishAsync(order, AppConstants.StockAuditChangeType.Return).ConfigureAwait(false);
            }

            return Ok(new { success = true, message = "Order cancelled successfully. Any paid refund requires manual staff confirmation." });
        }

    }
}
