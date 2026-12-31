using System.Diagnostics;
using System.Runtime.InteropServices;
using NAudio.Wave;
using D = System.Drawing;
using Microsoft.Win32;

namespace Aula;

sealed partial class Shell
{
    readonly Forms.NotifyIcon tray = new() { Text = "Aula F75 Max" };
    D.Icon? trayIcon;
    bool warned;
    CancellationTokenSource? reactive;
    [DllImport("user32.dll")] static extern bool DestroyIcon(nint icon);
    void InitTray()
    {
        tray.DoubleClick += (_, _) => ShowWindow();
        UpdateTray();
    }
    void ShowWindow()
    {
        AppWindow.Show();
        Activate();
    }
    void UpdateTray()
    {
        using var bitmap = new D.Bitmap(32, 32);
        using (var g = D.Graphics.FromImage(bitmap))
        {
            g.Clear(battery <= 15 ? D.Color.DarkRed : D.Color.FromArgb(16, 92, 162));
            using var font = new D.Font("Segoe UI", battery == 100 ? 13 : 18, D.FontStyle.Bold, D.GraphicsUnit.Pixel);
            using var format = new D.StringFormat { Alignment = D.StringAlignment.Center, LineAlignment = D.StringAlignment.Center };
            g.DrawString(battery?.ToString() ?? "A", font, D.Brushes.White, new D.RectangleF(0, 0, 32, 32), format);
        }
        var handle = bitmap.GetHicon();
        var old = trayIcon;
        trayIcon = (D.Icon)D.Icon.FromHandle(handle).Clone();
        DestroyIcon(handle);
        tray.Icon = trayIcon;
        old?.Dispose();
        tray.Visible = true;
        tray.Text = "Aula F75 Max · " + charge.Text;
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add(Strings.T("Открыть"), null, (_, _) => ShowWindow());
        foreach (var name in prefs.Profiles.Keys)
            menu.Items.Add("● " + name, null, (_, _) => DispatcherQueue.TryEnqueue(async () =>
            {
                if (!busy && reactive == null)
                {
                    if (!await SwitchProfile(name)) return;
                    await ApplyDraft();
                }
            }));
        var levels = new Forms.ToolStripMenuItem(Strings.T("Яркость"));
        foreach (byte value in new byte[] { 1, 2, 3, 4, 5 })
            levels.DropDownItems.Add(value.ToString(), null, (_, _) => DispatcherQueue.TryEnqueue(async () =>
            {
                if (!busy && reactive == null)
                {
                    draft = draft with
                    {
                        Level = value
                    };
                    await ApplyDraft();
                    Render();
                }
            }));
        menu.Items.Add(levels);
        menu.Items.Add(Strings.T("Остановить подсветку по нагрузке"), null, (_, _) => reactive?.Cancel());
        menu.Items.Add(Strings.T("Выход"), null, (_, _) => DispatcherQueue.TryEnqueue(() =>
        {
            if (busy || reactive != null)
            {
                reactive?.Cancel();
                ShowWindow();
                Tell(Strings.T("Дождитесь завершения операции и повторите выход."));
                return;
            }
            leaving = true;
            Close();
        }));
        var previous = tray.ContextMenuStrip;
        tray.ContextMenuStrip = menu;
        previous?.Dispose();
        if (battery <= 15 && !warned)
        {
            tray.ShowBalloonTip(6000, "Aula F75 Max", Strings.T("Низкий заряд: ") + battery + " %", Forms.ToolTipIcon.Warning);
            warned = true;
        }
        if (battery > 20)
            warned = false;
    }
    int musicEffect;
    volatile byte reactiveLevel = 4;
    readonly Music demo = new();
    Dictionary<int, int>? demoColors;
    void ReactivePage()
    {
        int mode = 0;
        Add(Flow(Label(Strings.T("Яркость")), Choices(["1", "2", "3", "4", "5"], reactiveLevel - 1,
            i => reactiveLevel = (byte)(i + 1))));
        Add(Label(Strings.T("Демонстрация музыки без звука")), Choices(["Hybrid Beat Wave", "Spectrum Analyzer", "Bass Ripple", "Frequency Zones", "Spectral Waterfall", "Reactive Plasma"], musicEffect, i => musicEffect = i));
        Add(Card(Col(Label(Strings.T("Реактивная подсветка"), 21), Label(Strings.T("Музыка использует системный звук через USB-C. После остановки возвращается предыдущий эффект.")),
            Choices([Strings.T("Процессор"), Strings.T("Видеокарта"), Strings.T("Оперативная память"), Strings.T("Музыка")], 0, i => mode = i),
            Row(Btn(Strings.T("Запустить"), () => StartReactive(mode), true), Btn(Strings.T("Остановить"), () => reactive?.Cancel())))));
    }
    async void StartReactive(int mode)
    {
        if (busy || reactive != null)
            return;
        if (mode == 3 && !usb)
        {
            Tell(Strings.T("Для музыки подключите USB-C."));
            return;
        }
        using var cancel = new CancellationTokenSource();
        reactive = cancel;
        bool wired = usb;
        var restore = applied ?? prefs.Profiles[prefs.Selected];
        Tell(Strings.T("Реактивная подсветка включена"));
        try
        {
            await Task.Run(() =>
            {
                using var meter = new Meter(mode);
                using var k = new Keyboard(wired);
                int last = -1;
                byte lastLevel = 0;
                try
                {
                    if (wired)
                        k.StartLive();
                    while (!cancel.Token.WaitHandle.WaitOne(mode == 3 ? 80 : wired ? 450 : 1000))
                    {
                        if (mode == 3)
                        {
                            k.Live(0, reactiveLevel, meter.Music.Frame(musicEffect));
                            last = 0;
                            continue;
                        }
                        double value = Math.Clamp((meter.Read() - .2) / .7, 0, 1);
                        int c = ((int)(255 * Math.Min(1, value * 2)) << 16) | ((int)(255 * Math.Min(1, (1 - value) * 2)) << 8);
                        byte level = reactiveLevel;
                        if (last != c || lastLevel != level)
                        {
                            k.Live(c, level);
                            last = c;
                            lastLevel = level;
                        }
                    }
                }
                finally { if (last != -1) k.Apply(restore); }
            });
            Tell(Strings.T("Реактивная подсветка остановлена"));
        }
        catch (Exception e) { Tell(e.Message); }
        finally { reactive = null; }
    }
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    void Settings()
    {
        using var reg = Registry.CurrentUser.OpenSubKey(RunKey);
        Add(Card(Col(Label(Strings.T("Приложение"), 19),
            Check(Strings.T("Сворачивать в трей при закрытии"), prefs.Tray, v => { prefs.Tray = v; prefs.Save(); }),
            Check(Strings.T("Запускать при входе в Windows"), reg?.GetValue("AulaF75Max") != null, v =>
            {
                try
                {
                    using var key = Registry.CurrentUser.CreateSubKey(RunKey);
                    if (v)
                        key.SetValue("AulaF75Max", $"\"{Environment.ProcessPath}\"");
                    else
                        key.DeleteValue("AulaF75Max", false);
                }
                catch (Exception e) { Tell(e.Message); }
            }), Label(Strings.T("Тема и акцентный цвет следуют настройкам Windows.")))),
            Card(Col(Label(Strings.T("Обновления · ") + Updates.Current.Split('+')[0], 19),
            Check(Strings.T("Автоматически проверять обновления"), prefs.Auto, v => { prefs.Auto = v; prefs.Save(); }),
            Check(Strings.T("Получать предварительные версии Alpha, Beta и RC"), prefs.Alpha, v => { prefs.Alpha = v; prefs.Save(); available = null; Render(); }),
            Btn(Strings.T("Проверить обновления"), () => CheckUpdates(true)))),
            Btn(Strings.T("Сброс клавиатуры"), async () =>
            {
                string? target;
                try
                {
                    target = Devices.Find(0xff13)?.DevicePath;
                }
                catch (Exception e) { Tell(e.Message); return; }
                if (target == null)
                {
                    Tell(Strings.T("Подключите USB-C"));
                    return;
                }
                if (await Confirm(Strings.T("Удалить настройки, макросы и назначения с подключённой клавиатуры? Это действие необратимо.")))
                    await Send(k => { if (k.Path != target) throw new IOException(Strings.T("Устройство изменилось")); k.Reset(); }, true);
            }));
        if (available is { } release)
            Add(Btn(Strings.T("Скачать и установить ") + release.Tag, () => Install(release), true));
    }
    void Help()
    {
        Guide();
        Add(Card(Col(Label(Strings.T("Подключение"), 20), Label(Strings.T("USB-C · экран, часы, сброс и музыка. Для 2,4 ГГц подключите приёмник и переключите клавиатуру в беспроводной режим. Bluetooth показывает заряд, если он доступен.")),
            Label(Strings.T("Подсветка · выберите эффект и нажмите «Применить». Для сохранения профиля введите новое имя и нажмите «Сохранить как».")),
            Label(Strings.T("Клавиши · выберите слой, затем клавишу. Для макроса запустите запись и используйте поле записи или схему. Применение заменяет весь выбранный слой.")))),
            Card(Col(Label(Strings.T("Диагностика"), 20), Label($"USB-C: {usb}   ·   2,4 ГГц: {radio}   ·   {charge.Text}"),
            Btn(Strings.T("Обновить"), () => Refresh()), Btn(Strings.T("Прочитать раскладку по USB"), async () =>
            {
                string dump = "";
                if (!await Work(async () => dump = await Task.Run(() =>
                {
                    using var keyboard = new Keyboard(true);
                    return keyboard.InspectKeymap();
                }))) return;
                var text = new TextBox { Text = dump, IsReadOnly = true, AcceptsReturn = true,
                    TextWrapping = TextWrapping.Wrap, MaxHeight = 360, FontFamily = new FontFamily("Consolas") };
                await new ContentDialog { XamlRoot = nav.XamlRoot, Title = Strings.T("Страницы раскладки"),
                    Content = text, CloseButtonText = Strings.T("Закрыть") }.ShowAsync();
            }), Label(Strings.T("Журнал действий"), 18), Label(string.Join(Environment.NewLine, log.Reverse())))));
    }
}

sealed class Meter : IDisposable
{
    readonly List<PerformanceCounter> counters = [];
    readonly int mode;
    ulong previousIdle, previousTotal;
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetSystemTimes(out ulong idle, out ulong kernel, out ulong user);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GlobalMemoryStatusEx([In, Out] uint[] status);
    readonly WasapiLoopbackCapture? audio;
    public readonly Music Music = new();
    public Meter(int mode)
    {
        this.mode = mode;
        try
        {
            if (mode == 3)
            {
                audio = new WasapiLoopbackCapture();
                if (audio.WaveFormat.BitsPerSample != 32)
                    throw new NotSupportedException(Strings.T("Требуется 32-битный звук"));
                audio.DataAvailable += (_, e) => Music.Feed(e.Buffer, e.BytesRecorded, audio.WaveFormat.Channels, audio.WaveFormat.SampleRate);
                audio.StartRecording();
                return;
            }
            if (mode == 1)
            {
                foreach (var id in new PerformanceCounterCategory("GPU Engine").GetInstanceNames().Where(s => s.Contains("engtype_3D")))
                    counters.Add(new("GPU Engine", "Utilization Percentage", id));
                if (counters.Count == 0)
                    throw new NotSupportedException(Strings.T("Нет доступных счётчиков GPU"));
            }

            Read();
        }
        catch { Dispose(); throw; }
    }
    public double Read()
    {

        if (mode == 0)
        {
            if (!GetSystemTimes(out var idle, out var kernel, out var user))
                throw new System.ComponentModel.Win32Exception();
            ulong total = kernel + user;
            double fraction = total == previousTotal ? 0 : 1 - (idle - previousIdle) / (double)(total - previousTotal);
            previousIdle = idle;
            previousTotal = total;
            return Math.Clamp(fraction, 0, 1);
        }
        if (mode == 2)
        {
            // MEMORYSTATUSEX: dwLength and dwMemoryLoad precede seven DWORDLONG fields.
            uint[] memory = new uint[16];
            memory[0] = 64;
            if (!GlobalMemoryStatusEx(memory))
                throw new System.ComponentModel.Win32Exception();
            return memory[1] / 100d;
        }
        return Math.Clamp(counters.Sum(c => c.NextValue()) / 100d, 0, 1);
    }
    public void Dispose()
    {
        audio?.Dispose();
        foreach (var c in counters)
            c.Dispose();
    }
}
