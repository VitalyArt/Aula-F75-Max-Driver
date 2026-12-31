using Microsoft.Web.WebView2.Core;
using System.Text.Json;

namespace Aula;

sealed partial class Shell
{
    readonly StackPanel boardHeader = Col();
    readonly Grid stage = new() { Height = 345, MaxWidth = 960, MinWidth = 640 };
    readonly WebView2 web = new()
    {
        Opacity = 0, IsHitTestVisible = false,
        DefaultBackgroundColor = Windows.UI.Color.FromArgb(0, 0, 0, 0)
    };
    Action<Key>? selectKey;
    bool sceneClosed;

    // Keep the WebView in the window tree even when a page hides the keyboard.
    void InitializeScene()
    {
        bool started = false, loaded = false, sending = false, failed = false;
        // WebView2 can composite transparent WebGL over its own opaque theme surface.
        // Use the same theme brush for the navigation pane content and the web surface.
        void MatchBackground()
        {
            var brush = (SolidColorBrush)Application.Current.Resources["SolidBackgroundFillColorBaseBrush"];
            nav.Resources["NavigationViewContentBackground"] = brush;
            web.DefaultBackgroundColor = brush.Color;
        }
        MatchBackground();
        nav.ActualThemeChanged += (_, _) => { if (!sceneClosed && !failed) MatchBackground(); };

        var keys = Keys.ToList();
        keys.Insert(keys.Count - 3, new("Fn", 96, 0));
        MapPositions(keys);
        var spinner = new ProgressRing { IsActive = true, Width = 36, Height = 36 };
        stage.Children.Add(web);
        stage.Children.Add(spinner);


        void UseNative()
        {
            if (sceneClosed || failed)
                return;
            failed = true;
            spinner.IsActive = false;
            stage.Children.Clear();
            web.Close();
            stage.Children.Add(NativeBoard(keys));
        }

        web.Loaded += async (_, _) =>
        {
            if (started || failed || sceneClosed)
                return;
            started = true;
            try
            {
                await web.EnsureCoreWebView2Async();
                if (sceneClosed)
                    return;
                MatchBackground();
                var view = web.CoreWebView2;
                const string address = "https://aula.invalid/index.html";
                view.SetVirtualHostNameToFolderMapping("aula.invalid", Path.Combine(AppContext.BaseDirectory, "F75"), CoreWebView2HostResourceAccessKind.Deny);
                view.Settings.AreDefaultContextMenusEnabled = false;
                view.NavigationCompleted += (_, e) => { if (!e.IsSuccess) UseNative(); };
                view.ProcessFailed += (_, e) =>
                {
                    if (e.ProcessFailedKind is CoreWebView2ProcessFailedKind.RenderProcessExited
                        or CoreWebView2ProcessFailedKind.BrowserProcessExited)
                        UseNative();
                };
                view.NavigationStarting += (_, e) => e.Cancel = e.Uri != address;
                view.WebMessageReceived += (_, e) =>
                {
                    if (failed || sceneClosed || e.Source != address)
                        return;
                    var msg = e.TryGetWebMessageAsString();
                    if (msg.StartsWith("scroll:") && page == 1 && int.TryParse(msg[7..], out int delta))
                        lightingScroll.ChangeView(null, lightingScroll.VerticalOffset + delta, null, true);
                    else if (msg == "loaded")
                    {
                        loaded = true;
                        paint?.Invoke();
                    }
                    else if (msg == "ready")
                    {
                        spinner.IsActive = false;
                        stage.Children.Remove(spinner);
                        web.IsHitTestVisible = true;
                        web.Opacity = 1;
                    }
                    else if (msg == "failed")
                        UseNative();
                    else if (int.TryParse(msg, out int i) && i >= 0 && i < keys.Count)
                        selectKey?.Invoke(keys[i]);
                };
                await view.AddScriptToExecuteOnDocumentCreatedAsync("window.Aula={post:x=>chrome.webview.postMessage(String(x))};window.addEventListener('wheel',e=>{if(window.scrollLighting && !e.ctrlKey){e.preventDefault();e.stopImmediatePropagation();Aula.post('scroll:'+Math.round(e.deltaY))}},{capture:true,passive:false})");
                if (!sceneClosed)
                    view.Navigate(address);
            }
            catch (Exception) { if (!sceneClosed) UseNative(); }
        };
        paint = async () =>
        {
            if (!loaded || failed || sending || sceneClosed)
                return;
            sending = true;
            try
            {
                double t = Environment.TickCount64 / 1000d;
                var rgb = keys.Select((k, i) => Preview(k, i, t)).ToArray();
                string highlight = string.Join(",", Enumerable.Range(0, keys.Count).Where(i => Highlight(keys[i])));
                var panel = JsonSerializer.Serialize(new
                {
                    battery,
                    flags = new[] { usb, !usb && !radio && battery.HasValue, radio }
                });
                await web.ExecuteScriptAsync($"window.scrollLighting={(page == 1 ? "true" : "false")};window.apply({JsonSerializer.Serialize(rgb)},[{highlight}],'',{panel})");
            }
            catch (Exception) { if (!sceneClosed) UseNative(); }
            finally { sending = false; }
        };
    }
}
