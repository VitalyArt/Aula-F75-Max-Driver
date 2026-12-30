namespace Aula;

sealed partial class Shell
{
    Action? paint;
    int tab;
    static readonly string[] Effects = [Strings.T("Выкл."), Strings.T("Статика"), Strings.T("При нажатии"), Strings.T("Затухание"), Strings.T("Мерцание"), Strings.T("Дождь"), Strings.T("Радуга"), Strings.T("Дыхание"), Strings.T("Спектр"), Strings.T("От центра"), Strings.T("Прокрутка"), Strings.T("Волна"), Strings.T("Вращение"), Strings.T("Взрыв"), Strings.T("Запуск"), Strings.T("Рябь"), Strings.T("Поток"), Strings.T("Пульсация"), Strings.T("Наклон"), Strings.T("Челнок")];
    internal static int Hue(double t)
    {
        double C(double x) => Math.Clamp(Math.Abs((x % 1) * 6 - 3) - 1, 0, 1);
        return ((int)(255 * C(t)) << 16) | ((int)(255 * C(t + 2.0 / 3)) << 8) | (int)(255 * C(t + 1.0 / 3));
    }
    int Preview(Key k, int i, double t)
    {
        if (page == 1 && tab == 2)
        {
            if (i == 0)
                demoColors = demo.Frame(musicEffect, true);
            return demoColors?.GetValueOrDefault(k.Index) ?? 0;
        }
        var l = draft;
        if (l.Mode == 0)
            return 0;
        if (l.Mode == 128)
            return l.Pixels?.GetValueOrDefault(k.Index) ?? 0;
        var x = i % 16;
        var y = i / 16;
        double r = Math.Sqrt((x - 7) * (x - 7) + (y - 2) * (y - 2));
        double d = l.Direction switch
        {
            0 => x,
            1 => y,
            2 => 16 - x,
            _ => 6 - y
        };
        t *= l.Speed * .22;
        double phase = l.Mode switch
        {
            1 => 0,
            4 => k.Index * 17.25 + t,
            5 => y * .16 + t + x * x,
            7 or 8 or 17 => t,
            9 or 13 or 15 => r * .15 - t,
            12 => Math.Atan2(y - 2, x - 7) / Math.Tau + t,
            18 => (x + y) * .07 - t,
            19 => Math.Abs(d - 8 - 7 * Math.Sin(t)) * .1,
            _ => d * .07 - t
        };
        int c = l.Rainbow ? Hue(100 + phase % 1) : l.Color;
        double level = l.Level * .2 * (l.Mode == 1 || (l.Mode is 6 or 8 or 11 && l.Rainbow) ? 1 : .58 + .42 * Math.Cos(phase * Math.Tau));
        return ((int)((c >> 16) * level) << 16) | ((int)(((c >> 8) & 255) * level) << 8) | (int)((c & 255) * level);
    }
    UIElement Board(Action<Key>? select = null)
    {
        var grid = new StackPanel { Spacing = 4, Background = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 28, 29, 32)), Padding = new Thickness(12), CornerRadius = new CornerRadius(12) };
        var keys = Keys.ToList();
        keys.Insert(keys.Count - 3, new("Fn", 96, 0));
        int start = 0;
        var caps = new List<(Button Button, Key Key)>();
        foreach (int count in new[] { 13, 15, 15, 14, 14, 9 })
        {
            var line = Row();
            line.Spacing = 3;
            foreach (var key in keys.Skip(start).Take(count))
            {
                double w = key.Name switch
                {
                    "Backspace" => 2,
                    "Tab" or "\\" => 1.5,
                    "Caps" or "RShift" => 1.75,
                    "Enter" or "LShift" => 2.25,
                    "Space" => 6.25,
                    "Ctrl" or "Win" or "LAlt" => 1.25,
                    _ => 1
                };
                var b = new Button
                {
                    Content = key.Name,
                    Width = w * 53 - 3,
                    Height = 45,
                    FontSize = 12,
                    Padding = new Thickness(0),
                    BorderThickness = new Thickness(1, 1, 1, 3),
                    Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
                    Background = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 48, 49, 54))
                };
                if (key.Name == "Left")
                    b.Margin = new Thickness(53, 0, 0, 0);
                if (key.Name is "F1" or "F5" or "F9")
                    b.Margin = new Thickness(13, 0, 0, 0);
                b.Click += (_, _) => select?.Invoke(key);
                caps.Add((b, key));
                line.Children.Add(b);
            }
            if (start == 0)
            {
                line.Children.Add(new TextBlock { Text = DateTime.Now.ToString("HH:mm") + "    ◉", Foreground = new SolidColorBrush(Microsoft.UI.Colors.White), FontSize = 18, Margin = new Thickness(12) });
            }
            start += count;
            grid.Children.Add(line);
        }
        paint = () =>
        {
            for (int i = 0; i < caps.Count; i++)
            {
                var (b, k) = caps[i];
                int c = page == 2 && k == selected ? 0xffffff : Preview(k, i, Environment.TickCount64 / 1000d);
                b.BorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(255, (byte)(c >> 16), (byte)(c >> 8), (byte)c));
            }
        };
        paint();
        animation.Start();
        return Scene(new Viewbox { Child = grid, MaxHeight = 355, Stretch = Stretch.Uniform }, keys, select);
    }
    void Home()
    {
        Add(Card(Col(Board(), Label("Aula F75 Max", 21), Label(charge.Text))));
        if (!usb && !radio)
            Add(Label(Strings.T("Для изменения настроек подключите клавиатуру через USB-C или приёмник 2,4 ГГц.")));
        Add(Profiles(), Row(Shortcut(Strings.T("Часы на экране"), Strings.T("Требуется USB-C"), Strings.T("Синхронизировать"), async () => await Send(k => k.Sync(), true)),
            Shortcut(Strings.T("Подсветка"), Strings.T("Эффекты, цвет и яркость"), Strings.T("Открыть подсветку"), () => nav.SelectedItem = nav.MenuItems[1]),
            Shortcut(Strings.T("Изображение"), Strings.T("Фото и GIF на дисплее"), Strings.T("Открыть экран"), () => nav.SelectedItem = nav.MenuItems[3])));
    }
    static Border Shortcut(string title, string hint, string button, Action action)
    {
        var b = Card(Col(Label(title, 18), Label(hint), Btn(button, action)));
        b.Width = 242;
        return b;
    }
    UIElement Profiles()
    {
        var names = prefs.Profiles.Keys.ToList();
        var name = new TextBox { Text = prefs.Selected, Width = 153, MaxLength = 50 };
        return Card(Row(Label(Strings.T("Профиль")), Choices(names, names.IndexOf(prefs.Selected), i => SelectProfile(names[i])),
            name, Btn(Strings.T("Сохранить"), () =>
            {
                string id = name.Text.Trim();
                if (id.Length == 0)
                    return;
                prefs.Profiles[id] = draft;
                SelectProfile(id);
            }), Btn(Strings.T("Удалить"), async () =>
            {
                if (names.Count > 1 && await Confirm(Strings.T("Удалить текущий профиль?")))
                {
                    prefs.Profiles.Remove(prefs.Selected);
                    SelectProfile(prefs.Profiles.Keys.First());
                }
            })));
    }
    void SelectProfile(string id)
    {
        prefs.Selected = id;
        draft = prefs.Profiles[id];
        prefs.Save();
        UpdateTray();
        Render();
    }
    async Task ApplyDraft()
    {
        var settings = draft;
        await Send(k => { k.Apply(settings); applied = settings; });
    }
    void LightingPage()
    {
        Add(Row(Btn(Strings.T("Эффекты"), () => { tab = 0; Render(); }, tab == 0), Btn(Strings.T("По клавишам"), () => { tab = 1; Render(); }, tab == 1), Btn(Strings.T("Реактивная"), () => { tab = 2; Render(); }, tab == 2)));
        if (tab == 2)
        {
            ReactivePage();
            return;
        }
        Add(Label(Strings.T("Предпросмотр · запись только после применения")), Board(k =>
        {
            if (tab != 1)
                return;
            var map = new Dictionary<int, int>(draft.Pixels ?? []) { [k.Index] = draft.Color };
            draft = draft with
            {
                Mode = 128,
                Pixels = map
            };
        }));
        if (tab == 0)
        {
            for (int j = 0; j < 20; j += 5)
            {
                var line = Row();
                for (int i = j; i < j + 5; i++)
                {
                    byte mode = (byte)i;
                    var b = Btn(Effects[i], () => { draft = draft with { Mode = mode }; Render(); }, i == draft.Mode);
                    b.Width = 145;
                    var brush = new LinearGradientBrush();
                    for (int stop = 0; stop < 7; stop++)
                    {
                        int value = mode switch
                        {
                            0 => 0x111111,
                            1 => draft.Color,
                            6 or 8 or 11 => Hue(stop / 6d),
                            _ => ((stop + mode) % 4 == 0 ? 0x101320 : Hue((mode + stop * .3) / 20d))
                        };
                        brush.GradientStops.Add(new GradientStop
                        {
                            Offset = stop / 6d,
                            Color = Windows.UI.Color.FromArgb(255, (byte)(value >> 16), (byte)(value >> 8), (byte)value)
                        });
                    }
                    b.Content = Col(new Border { Background = brush, Width = 111, Height = 18, CornerRadius = new CornerRadius(4) }, Label(Effects[i], 13));
                    Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, Effects[i]);
                    line.Children.Add(b);
                }
                Add(line);
            }
        }
        else
            Add(Label(Strings.T("Выберите цвет и нажмите на клавиши. Чёрный отключает светодиод.")));
        string[] levels = ["1", "2", "3", "4", "5"];
        Add(Row(Label(Strings.T("Яркость")), Choices(levels, draft.Level - 1, i => draft = draft with { Level = (byte)(i + 1) }),
            Label(Strings.T("Скорость")), Choices(levels, draft.Speed - 1, i => draft = draft with { Speed = (byte)(i + 1) }),
            Choices([Strings.T("Вправо"), Strings.T("Вниз"), Strings.T("Влево"), Strings.T("Вверх")], draft.Direction, i => draft = draft with { Direction = (byte)i }),
            Check(Strings.T("Радуга"), draft.Rainbow, v => draft = draft with { Rainbow = v })));
        var picker = new ColorPicker { IsAlphaEnabled = false, Color = Windows.UI.Color.FromArgb(255, (byte)(draft.Color >> 16), (byte)(draft.Color >> 8), (byte)draft.Color) };
        var color = Btn(Strings.T("Цвет ") + $"#{draft.Color:X6}", () => { });
        color.Flyout = new Flyout { Content = picker };
        picker.ColorChanged += (_, e) => { var c = e.NewColor; draft = draft with { Color = c.R << 16 | c.G << 8 | c.B }; color.Content = Strings.T("Цвет ") + $"#{draft.Color:X6}"; };
        Add(Row(color, Btn(Strings.T("Отменить"), () => { draft = prefs.Profiles[prefs.Selected]; Render(); }), Btn(Strings.T("Применить к клавиатуре"), async () => await ApplyDraft(), true)), Profiles());
    }
}
