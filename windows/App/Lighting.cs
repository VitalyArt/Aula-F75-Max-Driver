namespace Aula;

sealed partial class Shell
{
    Action? paint;
    int tab;
    static readonly string[] Effects = [Strings.T("Выкл."), Strings.T("Статика"), Strings.T("При нажатии"), Strings.T("Затухание"), Strings.T("Мерцание"), Strings.T("Дождь"), Strings.T("Радуга"), Strings.T("Дыхание"), Strings.T("Спектр"), Strings.T("От центра"), Strings.T("Прокрутка"), Strings.T("Волна"), Strings.T("Вращение"), Strings.T("Взрыв"), Strings.T("Запуск"), Strings.T("Рябь"), Strings.T("Поток"), Strings.T("Пульсация"), Strings.T("Наклон"), Strings.T("Челнок")];
    int Preview(Key k, int i, double t)
    {
        if (page == 1 && tab == 2)
        {
            if (i == 0)
                demoColors = demo.Frame(musicEffect, true);
            int color = demoColors?.GetValueOrDefault(k.Index) ?? 0;
            return LightingPreview.Sample(new Light(Color: color, Level: reactiveLevel), 0, 0, 0);
        }
        var l = draft;
        if (l.Mode == 0)
            return 0;
        if (l.Mode == 128)
            return l.Pixels?.GetValueOrDefault(k.Index) ?? 0;
        var (x, y) = positions[i];
        return LightingPreview.Sample(l, x, y, t);
    }

    readonly List<(double X, double Y)> positions = [];
    static double Units(Key key) => key.Name switch
    {
        "Backspace" => 2,
        "Tab" or "\\" => 1.5,
        "Caps" or "RShift" => 1.75,
        "Enter" or "LShift" => 2.25,
        "Space" => 6.25,
        "Ctrl" or "Win" or "LAlt" => 1.25,
        _ => 1
    };

    static readonly int[] RowLengths = [13, 15, 15, 14, 14, 9];
    void MapPositions(List<Key> keys)
    {
        int index = 0;
        for (int row = 0; row < RowLengths.Length; row++)
        {
            double x = 0;
            for (int column = 0; column < RowLengths[row]; column++)
            {
                var key = keys[index++];
                double width = Units(key);
                if (key.Name is "F1" or "F5" or "F9") x += .25;
                if (key.Name == "Left") x++;
                double y = row == 0 ? .5 : row + .75;
                if (row == 5 && column >= 6) y += .12;
                positions.Add(((x + width / 2) / 16, y / 6.4));
                x += width;
            }
        }
    }
    UIElement NativeBoard(List<Key> keys)
    {
        var grid = new StackPanel { Spacing = 4, Background = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 28, 29, 32)), Padding = new Thickness(12), CornerRadius = new CornerRadius(12) };
        int start = 0;
        var caps = new List<(Button Button, Key Key)>();
        foreach (int count in RowLengths)
        {
            var line = Row();
            line.Spacing = 3;
            foreach (var key in keys.Skip(start).Take(count))
            {
                double w = Units(key);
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
                b.Click += (_, _) => selectKey?.Invoke(key);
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
                int c = Highlight(k) ? 0xffffff : Preview(k, i, Environment.TickCount64 / 1000d);
                b.BorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(255, (byte)(c >> 16), (byte)(c >> 8), (byte)c));
            }
        };
        paint();
        return new Viewbox { Child = grid, MaxHeight = 355, Stretch = Stretch.Uniform };
    }
    void Home()
    {
        Add(Label("Aula F75 Max", 21), Label(charge.Text));
        if (!usb && !radio)
            Add(Label(Strings.T("Для изменения настроек подключите клавиатуру через USB-C или приёмник 2,4 ГГц.")));
        Add(Profiles(), Flow(Shortcut(Strings.T("Часы на экране"), Strings.T("Требуется USB-C"), Strings.T("Синхронизировать"), async () => await Send(k => k.Sync(), true)),
            Shortcut(Strings.T("Подсветка"), Strings.T("Эффекты, цвет и яркость"), Strings.T("Открыть подсветку"), () => nav.SelectedItem = nav.MenuItems[1]),
            Shortcut(Strings.T("Изображение"), Strings.T("Фото и GIF на дисплее"), Strings.T("Открыть экран"), () => nav.SelectedItem = nav.MenuItems[3])));
    }
    static Border Shortcut(string title, string hint, string button, Action action)
    {
        var b = Card(Col(Label(title, 18), Label(hint), Btn(button, action)));
        b.Width = 242;
        return b;
    }
    readonly HashSet<int> selection = [];
    bool Highlight(Key key) => page == 2 && key == selected ||
        page == 1 && tab == 1 && selection.Contains(key.Index);

    UIElement GroupEditor()
    {
        var count = Label("");
        void RefreshSelection()
        {
            count.Text = Strings.T("Выбрано клавиш") + " · " + selection.Count;
            paint?.Invoke();
        }
        selectKey = key =>
        {
            if (!selection.Add(key.Index)) selection.Remove(key.Index);
            RefreshSelection();
        };
        RefreshSelection();
        return Card(Col(count, Flow(
            Btn(Strings.T("Выбрать все"), () =>
            {
                selection.UnionWith(Keys.Select(k => (int)k.Index));
                selection.Add(96);
                RefreshSelection();
            }),
            Btn(Strings.T("Снять выделение"), () => { selection.Clear(); RefreshSelection(); }),
            Btn(Strings.T("Задать цвет"), () =>
            {
                if (selection.Count == 0) { Tell(Strings.T("Выберите клавиши на схеме")); return; }
                var map = Leds.ToDictionary(i => i, i => draft.Pixels?.GetValueOrDefault(i) ?? 0);
                foreach (var i in selection) map[i] = draft.Color;
                draft = draft with { Mode = 128, Pixels = map };
                selection.Clear();
                RefreshSelection();
            }, true))));
    }

    async Task<bool> SwitchProfile(string id)
    {
        if (id == prefs.Selected) return true;
        if (draft != prefs.Profiles[prefs.Selected])
        {
            ShowWindow();
            if (!await Confirm(Strings.T("Отменить несохранённые изменения и сменить профиль?")))
            {
                Render();
                return false;
            }
        }
        SelectProfile(id);
        return true;
    }

    UIElement Profiles()
    {
        var names = prefs.Profiles.Keys.ToList();
        var name = new TextBox { Text = prefs.Selected, Width = 165, MaxLength = 50 };
        void Save(bool rename)
        {
            string id = name.Text.Trim();
            if (id.Length == 0 || prefs.Profiles.ContainsKey(id))
            {
                Tell(Strings.T("Введите новое уникальное имя"));
                return;
            }
            if (rename)
            {
                prefs.Profiles[id] = prefs.Profiles[prefs.Selected];
                prefs.Profiles.Remove(prefs.Selected);
                prefs.Selected = id;
                prefs.Save();
                UpdateTray();
                Render();
                return;
            }
            prefs.Profiles[id] = draft;
            SelectProfile(id);
        }
        return Card(Col(Flow(Label(Strings.T("Профиль"), 16),
            Choices(names, names.IndexOf(prefs.Selected), async i => await SwitchProfile(names[i])),
            Btn(Strings.T("Обновить профиль"), () => { prefs.Profiles[prefs.Selected] = draft; SelectProfile(prefs.Selected); }),
            Btn(Strings.T("Удалить"), async () =>
            {
                if (names.Count > 1 && await Confirm(Strings.T("Удалить текущий профиль?")))
                {
                    prefs.Profiles.Remove(prefs.Selected);
                    SelectProfile(prefs.Profiles.Keys.First());
                }
            })),
            Flow(name, Btn(Strings.T("Сохранить как"), () => Save(false)),
                Btn(Strings.T("Переименовать"), () => Save(true)))));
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
        boardHeader.Children.Add(Flow(Btn(Strings.T("Эффекты"), () => { tab = 0; Render(); }, tab == 0), Btn(Strings.T("По клавишам"), () => { tab = 1; Render(); }, tab == 1), Btn(Strings.T("Реактивная"), () => { tab = 2; Render(); }, tab == 2)));
        if (tab == 2)
        {
            ReactivePage();
            return;
        }
        boardHeader.Children.Add(Label(Strings.T("Предпросмотр · запись только после применения")));
        if (tab == 0)
        {
            Add(EffectGrid());
        }
        else
            Add(GroupEditor());
        string[] levels = ["1", "2", "3", "4", "5"];
        Add(Card(Col(Flow(Label(Strings.T("Яркость")), Choices(levels, draft.Level - 1, i => draft = draft with { Level = (byte)(i + 1) }),
            Label(Strings.T("Скорость")), Choices(levels, draft.Speed - 1, i => draft = draft with { Speed = (byte)(i + 1) })),
            Flow(Choices([Strings.T("Вправо"), Strings.T("Вниз"), Strings.T("Влево"), Strings.T("Вверх")], draft.Direction, i => draft = draft with { Direction = (byte)i }),
            Check(Strings.T("Радуга"), draft.Rainbow, v => draft = draft with { Rainbow = v })))));
        var picker = new ColorPicker { IsAlphaEnabled = false, Color = Windows.UI.Color.FromArgb(255, (byte)(draft.Color >> 16), (byte)(draft.Color >> 8), (byte)draft.Color) };
        var color = Btn(Strings.T("Цвет ") + $"#{draft.Color:X6}", () => { });
        color.Flyout = new Flyout { Content = picker };
        picker.ColorChanged += (_, e) => { var c = e.NewColor; draft = draft with { Color = c.R << 16 | c.G << 8 | c.B }; color.Content = Strings.T("Цвет ") + $"#{draft.Color:X6}"; };
        Add(Flow(color, Btn(Strings.T("Отменить"), () => { draft = applied ?? prefs.Profiles[prefs.Selected]; Render(); }), Btn(Strings.T("Применить к клавиатуре"), async () => await ApplyDraft(), true)), Profiles());
    }
}
