using System;
using Microsoft.Data.SqlClient;
using System.Net;
using System.Threading.Tasks;
using HelmetCartelOrderingAndManagementSys.Constants;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Repositories;
using HelmetCartelOrderingAndManagementSys.Services;

using Microsoft.AspNetCore.Authorization;
using System.Security.Claims;
using Microsoft.AspNetCore.Mvc;
namespace HelmetCartelOrderingAndManagementSys.Controllers.Api
{
    [Route("api/v1/vouchers")]
    public sealed class VouchersController(VoucherRepository repository) : StoreApiController
    {

        [HttpPost, Route("validate")]
        public async Task<IActionResult> Validate(VoucherRequestDto request)
        {
            try
            {
                if (!ModelState.IsValid) return BadRequest(ModelState);
                if (request != null)
                {
                    var user = GetCurrentUser();
                    if (user != null)
                    {
                        request.UserId = user.Id;
                        if (string.IsNullOrWhiteSpace(request.CustomerEmail)) request.CustomerEmail = user.Email;
                    }
                }
                return Ok(ApiResponse<VoucherQuoteDto>.Ok(await new VoucherService(repository).PreviewAsync(request).ConfigureAwait(false)));
            }
            catch (ArgumentException e) { return VoucherError(e.Message); }
            catch (SqlException e) when (IsVoucherError(e)) { return VoucherError(e.Message); }
        }

        private UserProfileDto GetCurrentUser() => User.Identity?.IsAuthenticated == true ? new UserProfileDto { Id = ActorUserId, Email = User.FindFirstValue(ClaimTypes.Email) } : null;

        [HttpGet, Route("~/api/v1/admin/vouchers"), Authorize(Roles="Admin")]
        public async Task<IActionResult> List() => Ok(await repository.ListAsync().ConfigureAwait(false));

        [HttpPost, Route("~/api/v1/admin/vouchers"), Authorize(Roles="Admin")]
        public Task<IActionResult> Create(SaveVoucherDto request) => Save(0, request);

        [HttpPut, Route("~/api/v1/admin/vouchers/{id:int}"), Authorize(Roles="Admin")]
        public Task<IActionResult> Update(int id, SaveVoucherDto request) => id <= 0
            ? Task.FromResult(VoucherError("Invalid voucher ID.")) : Save(id, request);

        private async Task<IActionResult> Save(int id, SaveVoucherDto request)
        {
            try
            {
                if (!ModelState.IsValid) return BadRequest(ModelState);
                if (id < 0) throw new ArgumentException("Invalid voucher ID.");
                VoucherService.ValidateSave(request);
                return Ok(await repository.SaveAsync(id, request).ConfigureAwait(false));
            }
            catch (ArgumentException e) { return VoucherError(e.Message); }
            catch (SqlException e) when (IsVoucherError(e)) { return VoucherError(e.Message); }
            catch (SqlException e) when (e.Number == 2601 || e.Number == 2627) { return VoucherError("This voucher code already exists."); }
        }

        private IActionResult VoucherError(string message) => StatusCode((int)HttpStatusCode.BadRequest,
            ApiResponse<object>.Fail(message, AppConstants.ErrorCodes.InvalidVoucher));
        private static bool IsVoucherError(SqlException e) => e.Number >= AppConstants.Vouchers.FirstSqlError && e.Number <= AppConstants.Vouchers.LastSqlError;
    }
}
