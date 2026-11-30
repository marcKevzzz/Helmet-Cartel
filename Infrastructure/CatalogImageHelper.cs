using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
namespace HelmetCartelOrderingAndManagementSys.Infrastructure
{
    public static class CatalogImageHelper
    {
        private const string Folder = "/Content/images/catalog/";
        private static string ThumbnailUrl(string url)
        {
            using (var hash = SHA256.Create())
                return Folder + BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(url))).Replace("-", "").ToLowerInvariant() + ".jpg";
        }

        public static string GetUrl(string url)
        {
            if (string.IsNullOrWhiteSpace(url) || !url.StartsWith("/Content/images/", StringComparison.OrdinalIgnoreCase)) return url;
            url = url.Replace("/Content/images/helmets/", "/Content/images/products/helmets/");
            var thumbnail = ThumbnailUrl(url);
            return File.Exists(Runtime.MapPath("~" + thumbnail)) ? thumbnail : url;
        }

    }
}