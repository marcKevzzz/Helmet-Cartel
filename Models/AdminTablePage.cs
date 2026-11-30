using HelmetCartelOrderingAndManagementSys.Infrastructure;
using Microsoft.AspNetCore.WebUtilities;

namespace HelmetCartel.Models;

public sealed class AdminTablePage<T>
{
    private const int PageSize = 20;

    public AdminTablePage(IReadOnlyList<T> rows, int page)
    {
        Total = rows.Count;
        Pages = Math.Max(1, (Total + PageSize - 1) / PageSize);
        Page = Math.Clamp(page, 1, Pages);
        First = Total == 0 ? 0 : (Page - 1) * PageSize + 1;
        Rows = rows.Skip((Page - 1) * PageSize).Take(PageSize).ToArray();
    }

    public int Page { get; }
    public int Pages { get; }
    public int Total { get; }
    public int First { get; }
    public int Last => Total == 0 ? 0 : First + Rows.Count - 1;
    public IReadOnlyList<T> Rows { get; }
}

public static class AdminTableLinks
{
    public static string Change(HttpRequest request, params (string Key, string? Value)[] changes)
    {
        var query = request.Query.ToDictionary(pair => pair.Key, pair => (string?)pair.Value.ToString(), StringComparer.OrdinalIgnoreCase);
        foreach (var (key, value) in changes)
        {
            if (string.IsNullOrEmpty(value)) query.Remove(key);
            else query[key] = value;
        }
        return QueryHelpers.AddQueryString(request.Path.Value ?? "/", query);
    }

    public static List<PageLinkItem> Pages(HttpRequest request, int page, int pages) =>
        PaginationHelper.BuildPageLinks(page, pages, number => Change(request, ("page", number.ToString())));
}
