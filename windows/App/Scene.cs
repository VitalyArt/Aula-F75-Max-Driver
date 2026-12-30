using Microsoft.Web.WebView2.Core;
using System.Text.Json;

namespace Aula;

sealed partial class Shell
{
    // Reuse the offline Filament scene. A missing WebView2 runtime or WebGL
    // must not prevent editing the layout using native controls.
    UIElement Scene(UIElement fallback, List<Key> keys, Action<Key>? select)
    {
        var host = new Grid { Height = 345, MaxWidth = 960, MinWidth = 640 };
        host.Children.Add(fallback);
        var web = new WebView2 { Opacity = 0, IsHitTestVisible = false, DefaultBackgroundColor = Microsoft.UI.Colors.Transparent };
        host.Children.Add(web);
        bool loaded = false, closed = false, sending = false;
        var native = paint;
        void UseNative()
        {
            loaded = false;
            web.Opacity = 0;
            web.IsHitTestVisible = false;
            fallback.Visibility = Visibility.Visible;
        }
        web.Unloaded += (_, _) => { closed = true; loaded = false; web.Close(); };
        web.Loaded += async (_, _) =>
        {
            try
            {
                await web.EnsureCoreWebView2Async();
                if (closed)
                    return;
                var view = web.CoreWebView2;
                const string address = "https://aula.invalid/index.html";
                view.SetVirtualHostNameToFolderMapping("aula.invalid", Path.Combine(AppContext.BaseDirectory, "F75"), CoreWebView2HostResourceAccessKind.Deny);
                view.Settings.AreDefaultContextMenusEnabled = false;
                view.NavigationStarting += (_, e) => e.Cancel = e.Uri != address;
                view.WebMessageReceived += (_, e) =>
                {
                    if (closed || e.Source != address)
                        return;
                    var msg = e.TryGetWebMessageAsString();
                    if (msg == "loaded")
                    {
                        loaded = true;
                        fallback.Visibility = Visibility.Collapsed;
                        web.IsHitTestVisible = true;
                        web.Opacity = 1;
                    }
                    else if (msg == "failed")
                        UseNative();
                    else if (int.TryParse(msg, out int i) && i >= 0 && i < keys.Count)
                        select?.Invoke(keys[i]);
                };
                await view.AddScriptToExecuteOnDocumentCreatedAsync("window.Aula={post:x=>chrome.webview.postMessage(String(x))}");
                if (!closed)
                    view.Navigate(address);
            }
            catch (Exception) { if (!closed) UseNative(); }
        };
        paint = async () =>
        {
            if (!loaded)
            {
                native?.Invoke();
                return;
            }
            if (sending || closed)
                return;
            sending = true;
            try
            {
                double t = Environment.TickCount64 / 1000d;
                var rgb = keys.Select((k, i) => Preview(k, i, t)).ToArray();
                string highlight = page == 2 ? keys.IndexOf(selected).ToString() : "";
                var panel = JsonSerializer.Serialize(new
                {
                    battery,
                    flags = new[] { usb, !usb && !radio && battery.HasValue, radio }
                });
                await web.ExecuteScriptAsync($"window.apply({JsonSerializer.Serialize(rgb)},[{highlight}],'',{panel})");
            }
            catch (Exception) { if (!closed) UseNative(); }
            finally { sending = false; }
        };
        return host;
    }
}
