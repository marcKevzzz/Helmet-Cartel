using HelmetCartelOrderingAndManagementSys.Models.DTOs;

namespace HelmetCartel.Storefront;

public sealed record StoreHome(List<ProductListDto> NewArrivals, List<ProductListDto> TopSelling,
    List<ProductReviewDto> Reviews, int Brands, int Helmets, int Riders);

public sealed record StoreCatalog(ProductFilterParams Filter, PagedResult<ProductListDto> Products,
    List<CategoryDto> Categories, List<BrandDto> Brands)
{
    public string Heading => Filter.OnSale ? "HELMETS ON SALE"
        : !string.IsNullOrEmpty(Filter.Brand) ? Filter.Brand.ToUpperInvariant() + " HELMETS"
        : !string.IsNullOrEmpty(Filter.Category) ? Filter.Category.ToUpperInvariant() + " HELMETS"
        : Filter.SortBy == "newest" ? "NEW ARRIVALS" : "HELMETS";

    public string CountLabel => Products.Items.Count == 0 ? "Showing 0 Products"
        : $"Showing {(Products.Page - 1) * Products.PageSize + 1}–{(Products.Page - 1) * Products.PageSize + Products.Items.Count} of {Products.TotalCount} Products";
}

public sealed record StoreDetail(ProductListDto Product, List<ProductSpecificationDto> Specifications,
    List<ProductListDto> Related, List<ProductReviewDto> Reviews)
{
    public List<ProductGalleryImageDto> Gallery { get; } =
        new[] { new ProductGalleryImageDto { ImageUrl = Product.MainImageUrl, AltText = Product.Name } }
        .Concat(Product.GalleryImages.OrderBy(i => i.DisplayOrder))
        .Where(i => !string.IsNullOrWhiteSpace(i.ImageUrl))
        .DistinctBy(i => i.ImageUrl.TrimStart('~','/'), StringComparer.OrdinalIgnoreCase).ToList();
    public List<ProductVariantDto> Colors { get; } = Product.Variants.Where(v => !string.IsNullOrWhiteSpace(v.Color))
        .DistinctBy(v => v.Color, StringComparer.OrdinalIgnoreCase).ToList();
    public List<string> Sizes { get; } = Product.Variants.Where(v => !string.IsNullOrWhiteSpace(v.Size))
        .Select(v => v.Size.Trim().ToUpperInvariant() switch { "XXL" => "2XL", "XXXL" => "3XL", "XXXXL" => "4XL", var size => size })
        .Distinct().OrderBy(size => Array.IndexOf(new[] { "XXS","XS","S","M","L","XL","2XL","3XL","4XL","5XL" }, size) is var i && i >= 0 ? i : 100).ToList();

    public string Thumb(int index) => "gallery-thumb" + (index == 0 ? " active" : index >= 5 ? " gallery-thumb--hidden" : index == 4 && Gallery.Count > 5 ? " gallery-thumb--has-more" : "");
    public static string Initial(string name) => string.IsNullOrWhiteSpace(name) ? "?" : name.Trim()[..1].ToUpperInvariant();
    public static string Swatch(string color) => "swatch--" + (color?.ToLowerInvariant() switch {
        string s when s.Contains("gradient") || s.Contains("chameleon") || s.Contains("rainbow") => "gradient",
        string s when s.Contains("green") || s.Contains("olive") => "olive",
        string s when s.Contains("navy") || s.Contains("blue") => "navy",
        string s when s.Contains("black") => "black", string s when s.Contains("red") => "red",
        string s when s.Contains("white") => "white", string s when s.Contains("yellow") => "yellow",
        string s when s.Contains("orange") => "orange", _ => "charcoal"
    });

    public static string Stars(decimal rating) => string.Concat(Enumerable.Range(1, 5).Select(n =>
        $"<svg aria-hidden=\"true\" viewBox=\"0 0 24 24\" class=\"{(n <= rating ? "" : "star--empty")}\"><polygon points=\"12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2\"/></svg>"));
}
