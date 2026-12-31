global using Microsoft.UI.Xaml;
global using Microsoft.UI.Xaml.Controls;
global using Microsoft.UI.Xaml.Media;
global using static Aula.Packets;
global using Forms = System.Windows.Forms;
using System.Text.Json;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Devices.Enumeration;

namespace Aula;

sealed partial class App : Application
{
    [STAThread]
    static void Main()
    {
        bool smoke = Environment.GetCommandLineArgs().Contains("--smoke-test");
        using var mutex = new Mutex(true, @"Local\VitalyArt.AulaF75Max" + (smoke ? ".Smoke" : ""), out bool first);
        if (!first)
            return;
        Environment.SetEnvironmentVariable("WEBVIEW2_USER_DATA_FOLDER", Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AulaF75MaxData", "WebView2"));
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Start(_ =>
        {
            SynchronizationContext.SetSynchronizationContext(new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            _app = new App();
#if DEBUG
            if (smoke && Environment.GetCommandLineArgs().Contains("--dark")) _app.RequestedTheme = ApplicationTheme.Dark;
            if (smoke && Environment.GetCommandLineArgs().Contains("--light")) _app.RequestedTheme = ApplicationTheme.Light;
#endif
        });
    }
    static App? _app;
    Shell? window;
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        if (Environment.GetCommandLineArgs().Contains("--smoke-test"))
            UnhandledException += (_, e) => File.WriteAllText(Path.Combine(AppContext.BaseDirectory, "smoke-error.txt"), e.Exception.ToString());
        InitializeComponent();
        window = new Shell();
        window.Activate();
    }
}

sealed class Preferences
{
    public Dictionary<string, Light> Profiles { get; set; } = new() { { Strings.T("Основной"), new() } };
    public string Selected { get; set; } = Strings.T("Основной");
    public Dictionary<int, Binding>[] Layers { get; set; } = [[], []];
    public List<List<Stroke>> Macros { get; set; } = [];
    public bool Alpha
    {
        get; set;
    }
    public bool Auto { get; set; } = true;
    public bool Tray { get; set; } = true;
    public DateTime Checked
    {
        get; set;
    }
    public DateTime Attempt
    {
        get; set;
    }
    static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AulaF75MaxData");
    static readonly string FileName = Path.Combine(Folder, "settings.json");
    public static Preferences Load()
    {
        if (File.Exists(FileName))
        {
            try
            {
                var p = JsonSerializer.Deserialize<Preferences>(File.ReadAllText(FileName));
                if (p != null && p.Profiles.ContainsKey(p.Selected) && p.Layers.Length == 2)
                    return p;
            }
            catch (JsonException) { }
            File.Move(FileName, FileName + "." + DateTime.UtcNow.Ticks + ".bak");
        }
        return new();
    }
    public void Save()
    {
        Directory.CreateDirectory(Folder);
        File.WriteAllText(FileName + ".tmp", JsonSerializer.Serialize(this));
        File.Move(FileName + ".tmp", FileName, true);
    }
}

sealed partial class Shell : Window
{
    readonly Preferences prefs = Preferences.Load();

    readonly TextBlock status = Label(Strings.T("Поиск устройства…")), message = Label(""), charge = Label("");
    readonly NavigationView nav = new()
    {
        PaneDisplayMode = NavigationViewPaneDisplayMode.Left,
        OpenPaneLength = 220,
        IsSettingsVisible = false,
        IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed,
        IsPaneOpen = true
    };
    readonly string[] pages = [Strings.T("Обзор"), Strings.T("Подсветка"), Strings.T("Клавиши"), Strings.T("Экран"), Strings.T("Отклик и сон"), Strings.T("Настройки"), Strings.T("Помощь")];
    readonly Queue<string> log = new();
    readonly DispatcherTimer poll = new() { Interval = TimeSpan.FromSeconds(45) };
    readonly DispatcherTimer animation = new() { Interval = TimeSpan.FromMilliseconds(50) };
    int page;
    bool busy, usb, radio, leaving;
    int? battery;
    Light draft;
    Light? applied;
    static TextBlock Label(string s, int size = 14) => new() { Text = s, FontSize = size, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
    static StackPanel Col(params UIElement[] children) => Stack(Orientation.Vertical, children);
    static StackPanel Row(params UIElement[] children) => Stack(Orientation.Horizontal, children);
    static StackPanel Stack(Orientation orientation, UIElement[] children)
    {
        var p = new StackPanel { Orientation = orientation, Spacing = 12 };
        foreach (var c in children)
            p.Children.Add(c);
        return p;
    }
    static Border Card(UIElement child) => new()
    {
        Child = child,
        Padding = new Thickness(15),
        CornerRadius = new CornerRadius(9),
        Background = new SolidColorBrush(Windows.UI.Color.FromArgb(13, 128, 128, 128)),
        BorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(45, 128, 128, 128)),
        BorderThickness = new Thickness(1)
    };
    static Button Btn(string title, Action clicked, bool primary = false)
    {
        var b = new Button { Content = title };
        if (primary)
            b.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        b.Click += (_, _) => clicked();
        return b;
    }
    static ComboBox Choices(IEnumerable<string> options, int selected, Action<int> changed)
    {
        var c = new ComboBox { ItemsSource = options.ToArray(), SelectedIndex = selected, MinWidth = 104 };
        c.SelectionChanged += (_, _) => { if (c.SelectedIndex >= 0) changed(c.SelectedIndex); };
        return c;
    }
    static CheckBox Check(string name, bool initial, Action<bool> update)
    {
        var c = new CheckBox { Content = name, IsChecked = initial };
        c.Click += (_, _) => update(c.IsChecked == true);
        return c;
    }
    void Add(params UIElement[] elements)
    {
        foreach (var e in elements)
            body.Children.Add(e);
    }
    [System.Runtime.InteropServices.DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(nint window, int attribute, ref int value, int size);

    void UpdateTitleBar()
    {
        // Windows 10 before 20H1 uses the earlier immersive dark mode attribute.
        int attribute = OperatingSystem.IsWindowsVersionAtLeast(10, 0, 19041) ? 20 : 19;
        int dark = nav.ActualTheme == ElementTheme.Dark ? 1 : 0;
        DwmSetWindowAttribute(WinRT.Interop.WindowNative.GetWindowHandle(this), attribute, ref dark, sizeof(int));
    }

    public Shell()
    {
        Title = "Aula F75 Max Driver";
        draft = prefs.Profiles[prefs.Selected];
        var area = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(AppWindow.Id, Microsoft.UI.Windowing.DisplayAreaFallback.Primary).WorkArea;
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "icon.ico"));
        AppWindow.Resize(new Windows.Graphics.SizeInt32(Math.Min(1216, area.Width), Math.Min(880, area.Height)));
        if (Microsoft.UI.Composition.SystemBackdrops.MicaController.IsSupported())
            SystemBackdrop = new MicaBackdrop();
        var image = new Image { Source = new BitmapImage(new Uri(Path.Combine(AppContext.BaseDirectory, "icon.png"))), Width = 42, Height = 42 };
        nav.PaneHeader = Row(image, Col(Label("Aula F75 Max", 17), Label(Strings.T("Управление"), 12)));
        var footer = Col(status, Btn(Strings.T("Обновить"), () => Refresh()));
        footer.Margin = new Thickness(16, 8, 12, 12);
        nav.PaneFooter = footer;
        string[] glyphs = ["\uE80F", "\uE706", "\uE765", "\uE7F4", "\uEC4A", "\uE713", "\uE897"];
        for (int i = 0; i < pages.Length; i++)
        {
            var item = new NavigationViewItem { Content = pages[i], Tag = i, Icon = new FontIcon { Glyph = glyphs[i] } };
            if (i < 5)
                nav.MenuItems.Add(item);
            else
                nav.FooterMenuItems.Add(item);
        }
        var title = Label("", 29);
        nav.SelectionChanged += (_, e) =>
        {
            if (e.SelectedItem is NavigationViewItem item)
            {
                page = (int)item.Tag;
                title.Text = pages[page];
                Render();
            }
        };
        var header = new Grid();
        charge.HorizontalAlignment = HorizontalAlignment.Right;
        header.Children.Add(title);
        header.Children.Add(charge);
        var layout = new Grid { Padding = new Thickness(22, 14, 22, 16), RowSpacing = 12 };
        foreach (var height in new[] { GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto })
            layout.RowDefinitions.Add(new RowDefinition { Height = height });
        layout.Children.Add(header);
        InitializeScene();
        InitializeViewport(layout);
        Grid.SetRow(message, 2);
        layout.Children.Add(message);
        nav.Content = layout;
        Content = nav;
        nav.ActualThemeChanged += (_, _) => UpdateTitleBar();
        UpdateTitleBar();
        nav.SelectedItem = nav.MenuItems[0];
        if (body.Children.Count == 0)
        {
            title.Text = pages[0];
            Render();
        }
        if (!Environment.GetCommandLineArgs().Contains("--smoke-test"))
            InitTray();
        Closed += (_, e) =>
        {
            if (!leaving && (prefs.Tray || busy || reactive != null))
            {
                e.Handled = true;
                AppWindow.Hide();
                return;
            }
            poll.Stop();
            animation.Stop();
            sceneClosed = true;
            web.Close();
            tray.Dispose();
            trayIcon?.Dispose();
        };
        animation.Tick += (_, _) => { paint?.Invoke(); PaintTiles(); };
        poll.Tick += (_, _) => { Refresh(); CheckUpdates(false); };
        poll.Start();
        nav.KeyDown += (_, e) =>
        {
            var state = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(Windows.System.VirtualKey.Control);
            int index = (int)e.Key - (int)Windows.System.VirtualKey.Number1;
            if (state.HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down) && index >= 0 && index < pages.Length)
            {
                nav.SelectedItem = index < 5 ? nav.MenuItems[index] : nav.FooterMenuItems[index - 5];
                e.Handled = true;
            }
        };
        if (Environment.GetCommandLineArgs().Contains("--smoke-test"))
        {
            poll.Stop();
#if DEBUG
            if (Environment.GetCommandLineArgs().Contains("--visual"))
            {
                Title = "Aula · Visual QA";
                leaving = true;
                return;
            }
#endif
            nav.Loaded += async (_, _) =>
            {
                // No HID writes, update checks or profile mutations in CI.
                for (int i = 0; i < pages.Length; i++)
                {
                    nav.SelectedItem = i < 5 ? nav.MenuItems[i] : nav.FooterMenuItems[i - 5];
                    await Task.Delay(500);
                    if (i == 1)
                    {
                        body.MinHeight = lightingScroll.ActualHeight + 240;
                        await Task.Delay(200);
                        lightingScroll.ChangeView(null, 220, null, true);
                        await Task.Delay(350);
                        if (stage.ActualHeight != Compact || tiles.Count != 20)
                            throw new InvalidOperationException($"Lighting scroll failed {stage.ActualHeight} {lightingScroll.VerticalOffset} {lightingScroll.ScrollableHeight} {lightingScroll.ActualHeight}");
                        lightingScroll.ChangeView(null, 0, null, true);
                        await Task.Delay(350);
                        body.MinHeight = 0;
                        if (stage.ActualHeight != Expanded)
                            throw new InvalidOperationException($"Lighting reset failed {stage.ActualHeight} {lightingScroll.VerticalOffset}");
                    }
                    if (page != i || body.Children.Count == 0)
                        throw new InvalidOperationException("Empty page: " + pages[i]);
                }
                leaving = true;
                Close();
            };
        }
        else
            nav.Loaded += (_, _) => { Refresh(); CheckUpdates(false); };
    }
    void Render()
    {
        animation.Stop();
        ConfigureViewport();
        tiles.Clear();
        selectKey = null;
        boardHeader.Children.Clear();
        boardHeader.Visibility = page is 1 or 2 ? Visibility.Visible : Visibility.Collapsed;
        stage.Visibility = page <= 2 ? Visibility.Visible : Visibility.Collapsed;
        body.Children.Clear();
        switch (page)
        {
            case 0:
                Home();
                break;
            case 1:
                LightingPage();
                break;
            case 2:
                KeysPage();
                break;
            case 3:
                ScreenPage();
                break;
            case 4:
                PerformancePage();
                break;
            case 5:
                Settings();
                break;
            case 6:
                Help();
                break;
        }
        if (page <= 2)
        {
            paint?.Invoke();
            animation.Start();
        }
    }
    void Tell(string text)
    {
        message.Text = text;
        log.Enqueue($"{DateTime.Now:T}  {text}");
        if (log.Count > 100)
            log.Dequeue();
    }
    async Task<bool> Work(Func<Task> task)
    {
        if (busy || reactive != null)
        {
            Tell(Strings.T("Дождитесь завершения операции или остановите реактивную подсветку."));
            return false;
        }
        busy = true;
        boardHeader.IsHitTestVisible = stage.IsHitTestVisible = body.IsHitTestVisible = false;
        try
        {
            await task();
            return true;
        }
        catch (Exception ex) { Tell(ex.Message); return false; }
        finally { busy = false; boardHeader.IsHitTestVisible = stage.IsHitTestVisible = body.IsHitTestVisible = true; }
    }
    async Task Send(Action<Keyboard> action, bool? wired = null)
    {
        bool cable = wired ?? usb;
        await Work(async () =>
        {
            Tell(Strings.T("Передача…"));
            await Task.Run(() => { using var device = new Keyboard(cable); action(device); });
            Tell(Strings.T("Команды отправлены"));
        });
    }
    async void Refresh()
    {
        if (busy || reactive != null)
            return;
        await Work(async () =>
        {
            string before = charge.Text;
            (usb, radio, battery) = await Task.Run(() =>
            {
                bool u = Devices.Find(0xff13) != null, r = Devices.Find(0xff60) != null;
                int? level = null;
                if (r)
                {
                    using var k = new Keyboard(false);
                    level = k.Charge();
                }
                return (u, r, level);
            });
            string link = usb ? "USB-C" : radio ? Strings.T("2,4 ГГц") : Strings.T("Нет подключения");
            if (!usb && !radio)
            {
                const string property = "System.Devices.BatteryLife";
                var bt = await DeviceInformation.FindAllAsync(Windows.Devices.Bluetooth.BluetoothDevice.GetDeviceSelectorFromConnectionStatus(Windows.Devices.Bluetooth.BluetoothConnectionStatus.Connected), [property]);
                var dev = bt.FirstOrDefault(d => d.Name.Replace(" ", "").Contains("F75Max", StringComparison.OrdinalIgnoreCase));
                if (dev != null)
                {
                    link = Strings.T("Bluetooth · только заряд");
                    if (dev.Properties.TryGetValue(property, out var x) && x != null && Convert.ToInt32(x) is >= 0 and <= 100)
                        battery = Convert.ToInt32(x);
                }
            }
            status.Text = link;
            charge.Text = link + (battery is int b ? $"    {b} %" : "");
            UpdateTray();
            if (page == 0 && before != charge.Text)
                Render();
        });
    }
    async Task<bool> Confirm(string text)
    {
        var dialog = new ContentDialog { XamlRoot = nav.XamlRoot, Title = Strings.T("Подтверждение"), Content = text, PrimaryButtonText = Strings.T("Продолжить"), CloseButtonText = Strings.T("Отмена"), DefaultButton = ContentDialogButton.Close };
        return await dialog.ShowAsync() == ContentDialogResult.Primary;
    }
}
