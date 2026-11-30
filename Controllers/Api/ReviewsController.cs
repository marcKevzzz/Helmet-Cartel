using System;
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
    [Route("api/v1/reviews")]
    public class ReviewsController(IReviewRepository reviewRepository) : StoreApiController
    {

        [HttpGet]
        [Route("product/{productId:int}")]
        public async Task<IActionResult> GetProductReviews(int productId)
        {
            int? currentUserId = GetAuthenticatedUserId();
            var reviews = await reviewRepository.GetProductReviewsAsync(productId, includeHidden: false, currentUserId: currentUserId).ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<ProductReviewDto>>.Ok(reviews));
        }

        [HttpPost]
        [Route("report")]
        public async Task<IActionResult> ReportReview([FromBody] ReportReviewRequestDto request)
        {
            if (request == null || request.ReviewId <= 0)
            {
                return BadRequest("Invalid report request.");
            }

            string clientIp = GetClientIpAddress();
            int? userId = GetAuthenticatedUserId();

            var result = await reviewRepository.ReportReviewAsync(
                reviewId: request.ReviewId,
                userId: userId,
                ipAddress: clientIp,
                reason: string.IsNullOrWhiteSpace(request.Reason) ? "SPAM" : request.Reason.ToUpperInvariant(),
                notes: request.Notes
            ).ConfigureAwait(false);

            if (!result.Success)
            {
                return Ok(new
                {
                    success = false,
                    message = result.ErrorMessage ?? "Failed to report review."
                });
            }

            return Ok(new
            {
                success = true,
                message = "Thank you. Your report has been submitted for moderation."
            });
        }

        [HttpPost]
        [Route("")]
        [Authorize(Roles="Customer")]
        public async Task<IActionResult> AddReview([FromBody] AddReviewRequestDto request)
        {
            if (request == null || request.ProductId <= 0 || string.IsNullOrWhiteSpace(request.ReviewerName) || string.IsNullOrWhiteSpace(request.Comment))
            {
                return BadRequest("Product ID, Reviewer Name, and Review Comment are required.");
            }

            request.UserId = ActorUserId;

            if (request.Rating < 1 || request.Rating > 5)
            {
                return BadRequest("Rating must be between 1 and 5 stars.");
            }

            try
            {
                int newId = await reviewRepository.AddReviewAsync(request).ConfigureAwait(false);
                return Ok(new
                {
                    success = true,
                    reviewId = newId,
                    message = "Review submitted successfully."
                });
            }
            catch (Exception ex)
            {
                return InternalServerError(ex);
            }
        }

        [HttpGet]
        [Route("admin")]
        [Authorize(Roles="Staff,Admin")]
        public async Task<IActionResult> AdminGetReviews([FromQuery] string filter = "ALL", [FromQuery] string search = null)
        {
            var reviews = await reviewRepository.AdminGetReviewsAsync(filter, search).ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<AdminReviewDto>>.Ok(reviews));
        }

        [HttpPost]
        [Route("admin/{id:int}/toggle-visibility")]
        [Authorize(Roles="Staff,Admin")]
        public async Task<IActionResult> ToggleReviewVisibility(int id)
        {
            if (id <= 0) return BadRequest("Invalid review ID.");

            try
            {
                bool isHidden = await reviewRepository.ToggleReviewVisibilityAsync(id).ConfigureAwait(false);
                return Ok(new
                {
                    success = true,
                    reviewId = id,
                    isHidden = isHidden,
                    message = isHidden ? "Review has been hidden from storefront." : "Review is now visible on storefront."
                });
            }
            catch (Exception ex)
            {
                return Ok(new { success = false, message = ex.Message });
            }
        }

        [HttpDelete]
        [Route("admin/{id:int}")]
        [Authorize(Roles="Admin")]
        public async Task<IActionResult> AdminDeleteReview(int id)
        {
            if (id <= 0) return BadRequest("Invalid review ID.");

            try
            {
                bool success = await reviewRepository.DeleteReviewAsync(id).ConfigureAwait(false);
                return Ok(new
                {
                    success = true,
                    reviewId = id,
                    message = "Customer review has been permanently deleted."
                });
            }
            catch (Exception ex)
            {
                return Ok(new { success = false, message = ex.Message });
            }
        }

        private string GetClientIpAddress() => HttpContext.Connection.RemoteIpAddress?.ToString();
        private int? GetAuthenticatedUserId() => User.Identity?.IsAuthenticated == true ? ActorUserId : null;
    }
}