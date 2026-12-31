using System.Text.RegularExpressions;
namespace Aula;

public record Asset(string name, string browser_download_url, string? digest);
public record Release(string tag_name, bool draft, bool prerelease, Asset[] assets);
public record Update(string Tag, Asset File, Asset Signature);

public static class Releases
{
    public const string Repo = "VitalyArt/Aula-F75-Max-Driver";
    public static (Version Version, int Stage, int Number)? Parse(string tag)
    {
        var m = Regex.Match(tag, @"^v?(\d+\.\d+\.\d+)(?:-(alpha|beta|rc)\.?(\d+))?(?:\+[a-zA-Z0-9.-]+)?$");
        if (!m.Success || !Version.TryParse(m.Groups[1].Value, out var v))
            return null;
        int stage = m.Groups[2].Value switch
        {
            "alpha" => 0,
            "beta" => 1,
            "rc" => 2,
            _ => 3
        };
        int n = 0;
        if (stage < 3 && !int.TryParse(m.Groups[3].Value, out n))
            return null;
        return (v, stage, n);
    }
    public static Update? Latest(IEnumerable<Release> results, string current, string arch, bool alpha)
    {
        var installed = Parse(current);
        if (installed == null)
            return null;
        foreach (var release in results.Where(r => !r.draft).OrderByDescending(r => Parse(r.tag_name)))
        {
            string tag = release.tag_name;
            if (Parse(tag) is not { } v || v.CompareTo(installed.Value) <= 0 || !alpha && (release.prerelease || v.Stage != 3))
                continue;
            string name = $"AulaF75MaxDriver-v{tag.TrimStart('v')}-Windows-{arch}.exe";
            Asset? Match(string n) => release.assets.FirstOrDefault(a => a.name == n && a.browser_download_url == $"https://github.com/{Repo}/releases/download/{tag}/{n}");
            if (Match(name) is { } exe && Match(name + ".sig") is { } sig)
                return new(tag, exe, sig);
        }
        return null;
    }
}
