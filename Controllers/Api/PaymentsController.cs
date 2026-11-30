using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Http;
using System.Threading.Tasks;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Repositories;
using HelmetCartelOrderingAndManagementSys.Services;
using HelmetCartelOrderingAndManagementSys.Constants;
using Newtonsoft.Json;

using Microsoft.AspNetCore.Authorization;
using System.Security.Claims;
using Microsoft.AspNetCore.Mvc;
namespace HelmetCartelOrderingAndManagementSys.Controllers.Api
{
    [Route("api/v1/payments")]
    public class PaymentsController(IHitPayService hitPayService, IOrderService orderService, AdminDataRepository adminData, IUserRepository users, IConfiguration configuration, IWebHostEnvironment environment) : StoreApiController
    {

        [HttpPost]
        [IgnoreAntiforgeryToken, Route("hitpay-webhook")]
        public async Task<IActionResult> HitPayWebhook()
        {
            try
            {
                var formData = await Request.ReadFormAsync().ConfigureAwait(false);
                var dict = new Dictionary<string, string>();
                foreach (var key in formData.Keys)
                {
                    dict[key] = formData[key];
                }

                dict.TryGetValue("status", out var status);
                dict.TryGetValue("reference_number", out var referenceNumber);
                dict.TryGetValue("payment_id", out var paymentId);
                dict.TryGetValue("hmac", out var signature);
                var valid = hitPayService.VerifyWebhookSignature(dict);
                if (!valid)
                {
                    await LogWebhookAsync(paymentId, referenceNumber, dict, signature, false,
                        AppConstants.WebhookProcessingStatus.Rejected, "Invalid signature").ConfigureAwait(false);
                    System.Diagnostics.Debug.WriteLine("[PaymentsController] Webhook rejected: Invalid HMAC signature.");
                    return StatusCode((int)HttpStatusCode.BadRequest, new { message = "Invalid signature" });
                }

                var processingStatus = AppConstants.WebhookProcessingStatus.Processed;
                if (string.Equals(status, "completed", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrEmpty(referenceNumber))
                {
                    var processed = await orderService.ConfirmOnlinePaymentAsync(referenceNumber, paymentId).ConfigureAwait(false);
                    if (!processed) processingStatus = AppConstants.WebhookProcessingStatus.Duplicate;
                }

                await LogWebhookAsync(paymentId, referenceNumber, dict, signature, true, processingStatus, null).ConfigureAwait(false);

                return StatusCode((int)HttpStatusCode.OK, new { message = "Webhook received successfully" });
            }
            catch (Exception ex)
            {
                System.Diagnostics.Debug.WriteLine($"[PaymentsController] Webhook exception: {ex.Message}");
                return StatusCode((int)HttpStatusCode.InternalServerError, new { message = "Payment processing failed." });
            }
        }

        [HttpPost]
        [Microsoft.AspNetCore.Authorization.Authorize(Roles="Customer"), Route("simulate")]
        public async Task<IActionResult> SimulatePayment([FromBody] SimulatePaymentRequestDto request)
        {
            if (request == null || string.IsNullOrWhiteSpace(request.OrderNumber))
            {
                return BadRequest("Order number is required for payment simulation.");
            }

            var isSimulation = environment.IsDevelopment() && configuration.GetValue<bool>("HitPay:SimulationMode");
            if (!isSimulation)
            {
                return BadRequest("Payment simulation is only enabled when HitPay:SimulationMode is true.");
            }

            try
            {
                var order = await users
                    .GetUserOrderDetailsAsync(ActorUserId, null, request.OrderNumber);
                if (order == null) return NotFound();
                string channel = string.IsNullOrWhiteSpace(request.PaymentChannel) ? AppConstants.PaymentChannels.QrPh : request.PaymentChannel.ToUpperInvariant();
                string outcome = string.IsNullOrWhiteSpace(request.Outcome) ? "SUCCESS" : request.Outcome.ToUpperInvariant();

                if (outcome == "SUCCESS")
                {
                    string simGatewayRef = $"SIM-{channel}-{Guid.NewGuid().ToString("N").Substring(0, 8).ToUpperInvariant()}";
                    bool confirmed = await orderService.ConfirmOnlinePaymentAsync(request.OrderNumber, simGatewayRef).ConfigureAwait(false);

                    if (!confirmed)
                    {
                        return Ok(ApiResponse<object>.Fail("Order has already been processed or cannot accept payment.", AppConstants.ErrorCodes.OrderNotFound));
                    }

                    return Ok(ApiResponse<object>.Ok(new
                    {
                        orderNumber = request.OrderNumber,
                        paymentId = simGatewayRef,
                        channel = channel,
                        status = AppConstants.OrderStatus.Processing,
                        paymentStatus = AppConstants.PaymentStatus.Completed
                    }, "Simulated payment completed successfully."));
                }
                else
                {
                    // Record failed payment attempt in database using stored procedure
                    await adminData.QueryAsync(
                        "dbo.sp_RecordPaymentFailure",
                        AdminDataRepository.Param("@OrderNumber", request.OrderNumber)
                    ).ConfigureAwait(false);

                    return Ok(ApiResponse<object>.Fail("Payment simulation failed: Insufficient funds or card declined.", "SIMULATED_PAYMENT_DECLINED"));
                }
            }
            catch (Exception ex)
            {
                System.Diagnostics.Trace.TraceError($"[PaymentsController.SimulatePayment] Error simulating payment for {request.OrderNumber}: {ex}");
                return InternalServerError(ex);
            }
        }

        private Task LogWebhookAsync(string paymentId, string reference, Dictionary<string, string> payload,
            string signature, bool valid, string status, string error)
        {
            return adminData.QueryAsync("dbo.sp_LogHitPayWebhook",
                AdminDataRepository.Param("@HitPayPaymentId", paymentId),
                AdminDataRepository.Param("@ReferenceNumber", reference),
                AdminDataRepository.Param("@RawPayload", JsonConvert.SerializeObject(payload)),
                AdminDataRepository.Param("@SignatureReceived", signature),
                AdminDataRepository.Param("@IsSignatureValid", valid),
                AdminDataRepository.Param("@ProcessingStatus", status),
                AdminDataRepository.Param("@ErrorMessage", error));
        }
    }
}
