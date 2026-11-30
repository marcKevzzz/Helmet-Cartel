using System.Threading.Tasks;
using System.Text.RegularExpressions;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Repositories;

using Microsoft.AspNetCore.Authorization;
using System.Security.Claims;
using Microsoft.AspNetCore.Mvc;
namespace HelmetCartelOrderingAndManagementSys.Controllers.Api
{
    [Route("api/v1/products")]
    public class ProductsController(IProductRepository productRepository) : StoreApiController
    {

        [HttpGet]
        [Route("")]
        public async Task<IActionResult> GetProducts([FromQuery] ProductFilterParams filter)
        {
            filter ??= new ProductFilterParams();
            filter.Page = Math.Clamp(filter.Page, 1, int.MaxValue / 100);
            filter.PageSize = Math.Clamp(filter.PageSize, 1, 100);
            var result = await productRepository.GetProductsAsync(filter).ConfigureAwait(false);
            return Ok(ApiResponse<PagedResult<ProductListDto>>.Ok(result));
        }

        [HttpGet]
        [Route("{id:int}")]
        public async Task<IActionResult> GetProductById(int id)
        {
            var product = await productRepository.GetProductByIdAsync(id).ConfigureAwait(false);
            if (product == null)
            {
                return NotFound();
            }
            return Ok(ApiResponse<ProductListDto>.Ok(product));
        }

        [HttpGet]
        [Route("new-arrivals")]
        public async Task<IActionResult> GetNewArrivals([FromQuery] int count = 4)
        {
            var items = await productRepository.GetNewArrivalsAsync(count).ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<ProductListDto>>.Ok(items));
        }

        [HttpGet]
        [Route("top-selling")]
        public async Task<IActionResult> GetTopSelling([FromQuery] int count = 4)
        {
            var items = await productRepository.GetTopSellingAsync(count).ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<ProductListDto>>.Ok(items));
        }

        [HttpGet]
        [Route("categories")]
        public async Task<IActionResult> GetCategories()
        {
            var categories = await productRepository.GetCategoriesAsync().ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<CategoryDto>>.Ok(categories));
        }

        [HttpGet]
        [Route("brands")]
        public async Task<IActionResult> GetBrands()
        {
            var brands = await productRepository.GetBrandsAsync().ConfigureAwait(false);
            return Ok(ApiResponse<System.Collections.Generic.List<BrandDto>>.Ok(brands));
        }

        [HttpPost]
        [Route("{id:int}/colors")]
        [Authorize(Roles="Admin")]
        public async Task<IActionResult> AddProductColor(int id, [FromBody] AddProductColorDto request)
        {
            if (request == null || string.IsNullOrWhiteSpace(request.Color) ||
                !Regex.IsMatch(request.ColorHex ?? string.Empty, "^#[0-9A-Fa-f]{6}$"))
            {
                return BadRequest("Color name and six-digit hex are required. Use the admin catalog for gradients.");
            }

            var result = await productRepository.AddProductColorAsync(id, request.Color.Trim(), request.ColorHex.Trim()).ConfigureAwait(false);
            if (result == null)
            {
                return InternalServerError(new System.Exception("Failed to save product color."));
            }

            return Ok(ApiResponse<ProductColorDto>.Ok(result, "Product color successfully saved."));
        }
    }
}
