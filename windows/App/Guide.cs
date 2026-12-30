using System.Text.Json;
namespace Aula;

sealed partial class Shell
{
    int language = 1;
    bool mac;
    void Guide()
    {
        string[] codes = ["en", "ru", "es", "uz", "kk", "pt", "zh-Hans"];
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "guide.json")));
        var root = doc.RootElement;
        string T(string key) => root.GetProperty("strings").TryGetProperty(key, out var value) ? value.GetProperty(codes[language]).GetString()! : key;
        Add(Row(Label(T("title"), 21), Choices(["English", "Русский", "Español", "O‘zbek", "Қазақша", "Português", "中文"], language, i => { language = i; Render(); }),
            Choices(["Windows", "Mac"], mac ? 1 : 0, i => { mac = i == 1; Render(); })));
        foreach (var group in root.GetProperty("groups").EnumerateArray())
        {
            var box = Col(Label(T(group.GetProperty("id").GetString()!), 18), Label(T(group.GetProperty("note").GetString()!)));
            foreach (var entry in group.GetProperty("rows").EnumerateArray())
            {
                var mode = entry.GetProperty("mode").GetString();
                if (mode != "all" && mode != (mac ? "mac" : "windows"))
                    continue;
                var keys = string.Join(" + ", entry.GetProperty("keys").EnumerateArray().Select(k => k.GetString()));
                var action = T(entry.GetProperty("action").GetString()!);
                if (entry.GetProperty("hold").GetBoolean())
                    action += " · " + T("hold");
                var label = Label(keys);
                label.Width = 145;
                box.Children.Add(Row(label, Label(action)));
            }
            Add(Card(box));
        }
    }
}
