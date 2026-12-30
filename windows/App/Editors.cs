using D = System.Drawing;
using System.Drawing.Imaging;
using System.Buffers.Binary;

namespace Aula;

sealed partial class Shell
{
    Key selected = Keys.First(k => k.Name == "Q");
    int layer;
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
        var feedback = Label(Strings.T("Запись с экранных клавиш"));
        long last = 0;
        Add(Row(Btn(Strings.T("Основной слой"), () => { layer = 0; Render(); }, layer == 0), Btn("Fn", () => { layer = 1; Render(); }, layer == 1), Label("ANSI · F75 Max")),
            Board(k =>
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
                long now = Environment.TickCount64;
                events.Add(new(k.Usage, true, (ushort)(last == 0 ? 10 : Math.Clamp(now - last, 10, 65535))));
                events.Add(new(k.Usage, false, 40));
                last = now;
                feedback.Text = string.Join(" ", events.Where(e => e.Down).Select(e => Keys.First(a => a.Usage == e.Usage).Name));
            }));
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
                feedback.Text = Strings.T("Нажимайте клавиши на схеме");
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
        Add(Card(Col(Row(Label(Strings.T("Действие для ") + selected.Name), choice, record), feedback)),
            Label(Strings.T("В редакторе хранится локальная копия. Применение заменяет весь выбранный слой.")),
            Row(Btn(Strings.T("Очистить слой"), async () => { if (await Confirm(Strings.T("Очистить локальные назначения слоя?"))) { map.Clear(); prefs.Save(); Render(); } }),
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
        bool game = false;
        Add(Label(Strings.T("Настройки передаются через приёмник 2,4 ГГц. Значения ниже — параметры для записи.")),
            Card(Row(Label(Strings.T("Уровень отклика")), Choices(["1", "2", "3", "4", "5"], 2, i => response = (byte)(i + 1)))),
            Card(Row(Label(Strings.T("Автоматический сон")), Choices([Strings.T("Никогда"), Strings.T("1 мин"), Strings.T("5 мин"), Strings.T("30 мин")], 2, i => sleep = (byte)i))),
            Card(Check(Strings.T("Игровой режим · отключить Win, Alt+Tab и Alt+F4"), false, v => game = v)),
            Btn(Strings.T("Применить через приёмник"), async () => await Send(k => k.Configure(response, sleep, game), false), true));
    }
    void ScreenPage()
    {
        string? path = null;
        var file = Label(Strings.T("Фото или GIF · до 255 кадров"));
        int fit = 0;
        var crop = new Slider { Minimum = 0, Maximum = 100, Value = 50, Header = Strings.T("Положение квадратной области вдоль длинной стороны, %") };
        var slot = new NumberBox { Value = 1, Minimum = 1, Maximum = 255, Header = Strings.T("Слот"), SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline };
        var progress = new ProgressBar { Minimum = 0, Maximum = 100 };
        var preview = new Image { Height = 180, Width = 180, Stretch = Stretch.UniformToFill };
        Add(Label(Strings.T("Для управления дисплеем подключите USB-C.")),
            Card(Row(Label(Strings.T("Часы")), Btn(Strings.T("Синхронизировать"), async () => await Send(k => k.Sync(), true)))),
            Card(Col(Row(Btn(Strings.T("Выбрать файл"), () =>
            {
                using var picker = new Forms.OpenFileDialog { Filter = Strings.T("Изображения|*.jpg;*.jpeg;*.png;*.bmp;*.gif") };
                if (picker.ShowDialog() != Forms.DialogResult.OK)
                    return;
                path = picker.FileName;
                file.Text = Path.GetFileName(path);
                preview.Source = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(path));
            }), file), preview,
            Choices([Strings.T("Обрезать"), Strings.T("Вписать"), Strings.T("Растянуть")], 0, i =>
            {
                fit = i;
                crop.IsEnabled = i == 0;
                preview.Stretch = i == 0 ? Stretch.UniformToFill : i == 1 ? Stretch.Uniform : Stretch.Fill;
            }), crop, slot, progress,
            Btn(Strings.T("Загрузить на экран"), async () =>
            {
                if (path == null || double.IsNaN(slot.Value))
                {
                    Tell(Strings.T("Выберите файл и слот"));
                    return;
                }
                var source = path;
                var pos = crop.Value / 100;
                var target = (byte)slot.Value;
                var reporter = new Progress<int>(n => progress.Value = n);
                progress.Value = 0;
                await Send(k => k.Upload(Encode(source, pos, fit), target, reporter), true);
            }, true))));
    }
    static byte[] Encode(string file, double position, int fit)
    {
        using var image = D.Image.FromFile(file);
        bool gif = image.FrameDimensionsList.Contains(FrameDimension.Time.Guid);
        int count = gif ? image.GetFrameCount(FrameDimension.Time) : 1;
        if (count is < 1 or > 255)
            throw new InvalidDataException(Strings.T("Допускается до 255 кадров"));
        var delays = image.PropertyIdList.Contains(0x5100) ? image.GetPropertyItem(0x5100)?.Value : null;
        var bytes = new byte[count * 32768 + 4096];
        bytes[0] = (byte)count;
        int size = Math.Min(image.Width, image.Height);
        var source = new D.Rectangle((int)((image.Width - size) * position), (int)((image.Height - size) * position), size, size);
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
