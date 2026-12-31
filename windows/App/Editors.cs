using D = System.Drawing;
using System.Drawing.Imaging;
using System.Buffers.Binary;

namespace Aula;

sealed partial class Shell
{
    Key selected = Keys.First(k => k.Name == "Q");
    int layer;
    [System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint = "MapVirtualKeyW")]
    static extern uint MapVirtualKey(uint key, uint type);

    void KeysPage()
    {
        var map = prefs.Layers[layer];
        var actions = new List<(string Name, Binding? Value)> { (Strings.T("Заводское действие"), null) };
        actions.AddRange(Keys.Select(k => (k.Name, (Binding?)new Binding(2, k.Usage))));
        actions.AddRange([(Strings.T("Тише"), new(3, 0xea)), (Strings.T("Громче"), new(3, 0xe9)), (Strings.T("Без звука"), new(3, 0xe2)), (Strings.T("Пауза"), new(3, 0xcd)), (Strings.T("Далее"), new(3, 0xb5)), (Strings.T("Назад"), new(3, 0xb6))]);
        for (ushort i = 0; i < prefs.Macros.Count; i++)
            actions.Add((Strings.T("Макрос ") + (i + 1), new(6, i)));
        bool recording = false;
        var events = new List<Stroke>();
        var feedback = Label(Strings.T("Запись с клавиатуры или экранной схемы"));
        long last = 0;
        var held = new HashSet<byte>();
        boardHeader.Children.Add(Flow(Btn(Strings.T("Основной слой"), () => { layer = 0; Render(); }, layer == 0), Btn("Fn", () => { layer = 1; Render(); }, layer == 1), Label("ANSI · F75 Max")));
        selectKey = k =>
        {
            if (k.Usage == 0)
            {
                Tell(Strings.T("Назначение Fn изменить нельзя"));
                return;
            }
            if (!recording)
            {
                selected = k;
                Render();
                return;
            }
            Capture(k.Usage, true);
            Capture(k.Usage, false, 40);
        };
        void Capture(byte usage, bool down, ushort? delay = null)
        {
            if (usage == 0 || !(down ? held.Add(usage) : held.Remove(usage))) return;
            long now = Environment.TickCount64;
            events.Add(new(usage, down, delay ?? (ushort)(last == 0 ? 10 : Math.Clamp(now - last, 10, 65535))));
            last = now;
            feedback.Text = string.Join(" ", events.Where(e => e.Down).TakeLast(32)
                .Select(e => Keys.FirstOrDefault(a => a.Usage == e.Usage)?.Name ?? e.Usage.ToString("X2")));
        }
        var capture = Btn(Strings.T("Поле записи"), () => { });
        capture.Visibility = Visibility.Collapsed;
        void Physical(Microsoft.UI.Xaml.Input.KeyRoutedEventArgs e, bool down)
        {
            if (!recording) return;
            e.Handled = true;
            uint scan = e.KeyStatus.ScanCode;
            if (scan == 0) scan = MapVirtualKey((uint)e.OriginalKey, 4);
            Capture(MacroInput.Usage(scan & 255, e.KeyStatus.IsExtendedKey || scan > 255), down);
        }
        capture.PreviewKeyDown += (_, e) => Physical(e, true);
        capture.PreviewKeyUp += (_, e) => Physical(e, false);
        capture.LostFocus += (_, _) =>
        {
            foreach (byte key in held.ToArray()) Capture(key, false);
        };
        var clear = Btn(Strings.T("Очистить запись"), () =>
        {
            events.Clear();
            held.Clear();
            last = 0;
            feedback.Text = "";
            DispatcherQueue.TryEnqueue(() => capture.Focus(FocusState.Programmatic));
        });
        clear.Visibility = Visibility.Collapsed;
        var choice = Choices(actions.Select(a => a.Name), actions.FindIndex(a => a.Value == map.GetValueOrDefault(selected.Index)), i =>
        {
            if (actions[i].Value is Binding b)
                map[selected.Index] = b;
            else
                map.Remove(selected.Index);
            prefs.Save();
        });
        var record = Btn(Strings.T("Записать макрос"), () => { });
        record.Click += (_, _) =>
        {
            if (!recording)
            {
                recording = true;
                record.Content = Strings.T("Сохранить макрос");
                feedback.Text = Strings.T("Нажимайте клавиши на схеме или в поле записи. Для завершения нажмите «Сохранить макрос».");
                capture.Visibility = clear.Visibility = Visibility.Visible;
                DispatcherQueue.TryEnqueue(() => capture.Focus(FocusState.Programmatic));
                return;
            }
            if (events.Count > 0)
            {
                try
                {
                    Library([.. prefs.Macros, events]);
                    prefs.Macros.Add(events);
                    map[selected.Index] = new(6, (ushort)(prefs.Macros.Count - 1));
                    prefs.Save();
                }
                catch (InvalidDataException e) { Tell(e.Message); }
            }
            Render();
        };
        Add(Card(Col(Flow(Label(Strings.T("Действие для ") + selected.Name), choice, record, capture, clear), feedback)),
            Label(Strings.T("В редакторе хранится локальная копия. Применение заменяет весь выбранный слой.")),
            Flow(Btn(Strings.T("Очистить слой"), async () => { if (await Confirm(Strings.T("Очистить локальные назначения слоя?"))) { map.Clear(); prefs.Save(); Render(); } }),
            Btn(Strings.T("Применить слой"), async () =>
            {
                bool fn = layer == 1;
                if (!await Confirm(Strings.T("Заменить весь слой ") + (fn ? "Fn" : "ANSI") + Strings.T("? Назначения из других утилит и записываемые слоты макросов могут быть потеряны.")))
                    return;
                var copy = new Dictionary<int, Binding>(map);
                var library = prefs.Macros.ToList();
                await Send(k => k.Assign(fn, copy, library));
            }, true)));
    }
    void PerformancePage()
    {
        byte response = 3, sleep = 2;
        var game = new CheckBox { Content = Strings.T("Игровой режим · отключить Win, Alt+Tab и Alt+F4") };
        Add(Label(Strings.T("Настройки передаются через приёмник 2,4 ГГц. Значения ниже — параметры для записи.")),
            Card(Flow(Label(Strings.T("Уровень отклика")), Choices(["1", "2", "3", "4", "5"], 2, i => response = (byte)(i + 1)))),
            Card(Flow(Label(Strings.T("Автоматический сон")), Choices([Strings.T("Никогда"), Strings.T("1 мин"), Strings.T("5 мин"), Strings.T("30 мин")], 2, i => sleep = (byte)i))),
            Card(Flow(game, Btn(Strings.T("Восстановить Win и сочетания"), async () =>
            {
                game.IsChecked = false;
                await Send(k => k.Configure(response, sleep, false), false);
            }))),
            Btn(Strings.T("Применить через приёмник"), async () =>
            {
                bool enabled = game.IsChecked == true;
                await Send(k => k.Configure(response, sleep, enabled), false);
            }, true));
    }
    void ScreenPage()
    {
        string? path = null;
        var file = Label(Strings.T("Фото или GIF · до 255 кадров"));
        int fit = 0;
        var zoom = new Slider { Header = Strings.T("Масштаб"), Minimum = 1, Maximum = 5, StepFrequency = .05, Value = 1, Width = 200 };
        var preview = new Image { Stretch = Stretch.Fill };
        const int side = 200;
        var frame = new Canvas { Width = side, Height = side, Background = new SolidColorBrush(Microsoft.UI.Colors.Black),
            Clip = new RectangleGeometry { Rect = new Windows.Foundation.Rect(0, 0, side, side) } };
        frame.Children.Add(preview);
        double x = .5, y = .5;
        int width = 1, height = 1;
        void Position()
        {
            var (left, top, size) = new Crop(x, y, zoom.Value).Bounds(width, height);
            double scale = side / (double)(fit == 1 ? Math.Max(width, height) : size);
            preview.Width = fit == 2 ? side : width * scale;
            preview.Height = fit == 2 ? side : height * scale;
            Canvas.SetLeft(preview, fit == 0 ? -left * scale : (side - preview.Width) / 2);
            Canvas.SetTop(preview, fit == 0 ? -top * scale : (side - preview.Height) / 2);
        }
        void ResetCrop()
        {
            x = y = .5;
            zoom.Value = 1;
            Position();
        }
        zoom.ValueChanged += (_, _) => Position();
        frame.ManipulationMode = Microsoft.UI.Xaml.Input.ManipulationModes.TranslateX |
            Microsoft.UI.Xaml.Input.ManipulationModes.TranslateY;
        frame.ManipulationDelta += (_, e) =>
        {
            if (fit != 0) return;
            if (preview.Width > side) x = Math.Clamp(x - e.Delta.Translation.X / (preview.Width - side), 0, 1);
            if (preview.Height > side) y = Math.Clamp(y - e.Delta.Translation.Y / (preview.Height - side), 0, 1);
            Position();
        };
        var crop = Col(zoom, Btn(Strings.T("Сбросить кадрирование"), ResetCrop));
        var editor = Flow(frame, crop);
        editor.Visibility = Visibility.Collapsed;
        var slot = new NumberBox { Width = 160, HorizontalAlignment = HorizontalAlignment.Left, Value = 1, Minimum = 1, Maximum = 255, Header = Strings.T("Слот"), SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline };
        var progress = new ProgressBar { Minimum = 0, Maximum = 100 };

        Add(Label(Strings.T("Для управления дисплеем подключите USB-C.")),
            Card(Flow(Label(Strings.T("Часы")), Btn(Strings.T("Синхронизировать"), async () => await Send(k => k.Sync(), true)))),
            Card(Col(Flow(Btn(Strings.T("Выбрать файл"), () =>
            {
                using var picker = new Forms.OpenFileDialog { Filter = Strings.T("Изображения|*.jpg;*.jpeg;*.png;*.bmp;*.gif") };
                if (picker.ShowDialog() != Forms.DialogResult.OK)
                    return;
                try
                {
                    using var image = D.Image.FromFile(picker.FileName);
                    width = image.Width;
                    height = image.Height;
                }
                catch (Exception ex) { Tell(ex.Message); return; }
                path = picker.FileName;
                editor.Visibility = Visibility.Visible;
                ResetCrop();
                file.Text = Path.GetFileName(path);
                preview.Source = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(path));
            }), file), editor,
            Choices([Strings.T("Обрезать"), Strings.T("Вписать"), Strings.T("Растянуть")], 0, i =>
            {
                fit = i;
                crop.Visibility = i == 0 ? Visibility.Visible : Visibility.Collapsed;
                Position();
            }), slot, progress,
            Btn(Strings.T("Загрузить на экран"), async () =>
            {
                if (path == null || double.IsNaN(slot.Value))
                {
                    Tell(Strings.T("Выберите файл и слот"));
                    return;
                }
                var source = path;
                var pos = new Crop(x, y, zoom.Value);
                var target = (byte)slot.Value;
                var reporter = new Progress<int>(n => progress.Value = n);
                progress.Value = 0;
                await Send(k => k.Upload(Encode(source, pos, fit), target, reporter), true);
            }, true))));
    }
    static byte[] Encode(string file, Crop position, int fit)
    {
        using var image = D.Image.FromFile(file);
        bool gif = image.FrameDimensionsList.Contains(FrameDimension.Time.Guid);
        int count = gif ? image.GetFrameCount(FrameDimension.Time) : 1;
        if (count is < 1 or > 255)
            throw new InvalidDataException(Strings.T("Допускается до 255 кадров"));
        var delays = image.PropertyIdList.Contains(0x5100) ? image.GetPropertyItem(0x5100)?.Value : null;
        var bytes = new byte[count * 32768 + 4096];
        bytes[0] = (byte)count;
        var (left, top, size) = position.Bounds(image.Width, image.Height);
        var source = new D.Rectangle(left, top, size, size);
        var target = new D.Rectangle(0, 0, 128, 128);
        if (fit != 0)
            source = new D.Rectangle(0, 0, image.Width, image.Height);
        if (fit == 1)
        {
            double scale = 128.0 / Math.Max(image.Width, image.Height);
            int w = Math.Max(1, (int)(image.Width * scale)), h = Math.Max(1, (int)(image.Height * scale));
            target = new D.Rectangle((128 - w) / 2, (128 - h) / 2, w, h);
        }
        using var frame = new D.Bitmap(128, 128);
        for (int i = 0; i < count; i++)
        {
            if (gif)
                image.SelectActiveFrame(FrameDimension.Time, i);
            bytes[i + 1] = (byte)(delays?.Length >= 4 * i + 4 ? Math.Clamp(BitConverter.ToInt32(delays, 4 * i) * 5, 1, 255) : 50);
            using (var g = D.Graphics.FromImage(frame))
            {
                g.Clear(D.Color.Black);
                g.InterpolationMode = D.Drawing2D.InterpolationMode.HighQualityBicubic;
                g.DrawImage(image, target, source, D.GraphicsUnit.Pixel);
            }
            for (int y = 0; y < 128; y++)
                for (int x = 0; x < 128; x++)
                {
                    var c = frame.GetPixel(x, y);
                    BinaryPrimitives.WriteUInt16LittleEndian(bytes.AsSpan(256 + i * 32768 + 2 * (128 * y + x)), (ushort)((c.R >> 3) << 11 | (c.G >> 2) << 5 | c.B >> 3));
                }
        }
        return bytes;
    }
}
