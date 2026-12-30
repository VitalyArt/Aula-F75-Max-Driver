using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Net.Http.Json;
using System.Diagnostics;

namespace Aula;

static class Updates
{
    public static string Current => typeof(App).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion;
    static readonly HttpClient Client = new() { Timeout = TimeSpan.FromMinutes(5), DefaultRequestHeaders = { { "User-Agent", "AulaF75MaxDriver/Windows" } } };
    public static async Task<Update?> Latest(bool alpha)
    {
        var releases = await Client.GetFromJsonAsync<Release[]>($"https://api.github.com/repos/{Releases.Repo}/releases?per_page=100");
        return Releases.Latest(releases ?? [], Current, RuntimeInformation.ProcessArchitecture.ToString().ToLowerInvariant(), alpha);
    }
    public static async Task Launch(Update update)
    {
        string key = typeof(App).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().Single(a => a.Key == "UpdateKey").Value ?? "";
        if (key.Length == 0)
            throw new InvalidOperationException(Strings.T("В сборке отсутствует ключ проверки обновлений"));
        string dest = Path.Combine(Directory.CreateTempSubdirectory("Aula-").FullName, update.File.name);
        var signature = await Client.GetByteArrayAsync(update.Signature.browser_download_url);
        using var rsa = RSA.Create();
        rsa.ImportSubjectPublicKeyInfo(Convert.FromBase64String(key), out _);
        using (var file = new FileStream(dest, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None))
        {
            using var response = await Client.GetAsync(update.File.browser_download_url, HttpCompletionOption.ResponseHeadersRead);
            response.EnsureSuccessStatusCode();
            await response.Content.CopyToAsync(file);
            file.Position = 0;
            var hash = await SHA256.HashDataAsync(file);
            if (!rsa.VerifyHash(hash, signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1) ||
               update.File.digest is string digest && !digest.Equals("sha256:" + Convert.ToHexString(hash), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException(Strings.T("Не удалось подтвердить подлинность установщика"));
        }
        bool user = File.Exists(Path.Combine(AppContext.BaseDirectory, "current-user.flag"));
        if (Process.Start(new ProcessStartInfo(dest, user ? "/CURRENTUSER" : "/ALLUSERS") { UseShellExecute = true }) == null)
            throw new IOException(Strings.T("Не удалось запустить установщик"));
    }
}
sealed partial class Shell
{
    Update? available;
    bool checking;
    async void CheckUpdates(bool manual)
    {
        var now = DateTime.UtcNow;
        if (checking || !manual && (!prefs.Auto || now - prefs.Checked < TimeSpan.FromDays(1) || now - prefs.Attempt < TimeSpan.FromHours(1)))
            return;
        checking = true;
        bool channel = prefs.Alpha;
        try
        {
            prefs.Attempt = now;
            prefs.Save();
            var next = await Updates.Latest(channel);
            if (channel != prefs.Alpha)
                return;
            available = next;
            prefs.Checked = now;
            prefs.Save();
            if (next != null)
            {
                Tell(Strings.T("Доступна ") + next.Tag + Strings.T(" · откройте Настройки"));
                tray.ShowBalloonTip(6000, "Aula F75 Max", message.Text, Forms.ToolTipIcon.Info);
            }
            else if (manual)
                Tell(Strings.T("Подходящих обновлений нет"));
            if (page == 5)
                Render();
        }
        catch (Exception e) { Tell(Strings.T("Обновления: ") + e.Message); }
        finally { checking = false; }
    }
    async void Install(Update release)
    {
        if (await Work(async () => { Tell(Strings.T("Загрузка и проверка подписи…")); await Updates.Launch(release); }))
        {
            leaving = true;
            Close();
        }
    }
}
