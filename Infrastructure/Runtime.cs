internal static class Runtime
{
    internal static string WebRoot { get; set; }
    internal static string MapPath(string path) => Path.Combine(WebRoot,path.TrimStart('~','/'));
}
