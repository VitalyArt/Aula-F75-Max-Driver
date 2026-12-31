using Microsoft.UI.Xaml.Media.Imaging;
using System.Runtime.InteropServices.WindowsRuntime;

namespace Aula;

sealed partial class Shell
{
    const double Compact = 96;
    const double Expanded = 280;
    readonly ScrollViewer outer = new();
    readonly ScrollViewer lightingScroll = new() { Margin = new Thickness(0, Compact + 12, 0, 0) };
    readonly StackPanel standardBody = Col();
    readonly StackPanel lightingBody = Col();
    StackPanel body => page == 1 ? lightingBody : standardBody;
    int previousPage = -1, previousTab = -1;

    void InitializeViewport(Grid layout)
    {
        var content = new Grid { RowSpacing = 10 };
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition());
        content.Children.Add(boardHeader);
        foreach (var element in new FrameworkElement[] { lightingScroll, stage, standardBody })
        {
            Grid.SetRow(element, 1);
            content.Children.Add(element);
        }
        stage.VerticalAlignment = VerticalAlignment.Top;
        // A fixed spacer keeps the scroll extent independent of the model height.
        lightingScroll.Content = new Border { Padding = new Thickness(0, Expanded - Compact, 12, 8), Child = lightingBody };
        lightingScroll.ViewChanged += (_, _) => ResizeBoard();
        outer.Content = content;
        outer.VerticalContentAlignment = VerticalAlignment.Stretch;
        Grid.SetRow(outer, 1);
        layout.Children.Add(outer);
    }

    void ResizeBoard()
    {
        if (page == 1)
            stage.Height = Math.Max(Compact, Expanded - lightingScroll.VerticalOffset);
    }

    void ConfigureViewport()
    {
        bool lighting = page == 1;
        if (previousPage != page)
        {
            outer.ChangeView(0, 0, null, true);
            outer.VerticalScrollBarVisibility = lighting ? ScrollBarVisibility.Disabled : ScrollBarVisibility.Auto;
            outer.HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled;
            lightingScroll.Visibility = lighting ? Visibility.Visible : Visibility.Collapsed;
            standardBody.Visibility = lighting ? Visibility.Collapsed : Visibility.Visible;
            stage.MinWidth = 0;
            if (!lighting)
            {
                stage.Height = 345;
                standardBody.Margin = new Thickness(0, page <= 2 ? 357 : 0, 0, 0);
            }
            else
                standardBody.Children.Clear();
        }
        if (lighting && (previousPage != page || previousTab != tab))
            lightingScroll.ChangeView(0, 0, null, true);
        previousPage = page;
        previousTab = tab;
        ResizeBoard();
    }

    readonly List<WriteableBitmap> tiles = [];
    readonly byte[] pixels = new byte[86 * 46 * 4];

    Grid EffectGrid()
    {
        var grid = new Grid { ColumnSpacing = 10, RowSpacing = 10 };
        for (byte i = 0; i < Effects.Length; i++)
        {
            byte mode = i;
            var bitmap = new WriteableBitmap(86, 46);
            tiles.Add(bitmap);
            var button = Btn(Effects[i], () => { draft = draft with { Mode = mode }; Render(); }, mode == draft.Mode);
            button.HorizontalAlignment = HorizontalAlignment.Stretch;
            button.Padding = new Thickness(2, 7, 2, 6);
            var swatch = new Border { Width = 86, Height = 46, CornerRadius = new CornerRadius(7),
                Background = new ImageBrush { ImageSource = bitmap } };
            var name = Label(Effects[i], 12);
            name.HorizontalAlignment = HorizontalAlignment.Center;
            var stack = Col(swatch, name);
            stack.Spacing = 5;
            button.Content = stack;
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, Effects[i]);
            grid.Children.Add(button);
        }
        void Arrange(double width)
        {
            int columns = Math.Clamp((int)((width + 10) / 112), 1, Effects.Length);
            if (columns == grid.ColumnDefinitions.Count) return;
            grid.ColumnDefinitions.Clear();
            grid.RowDefinitions.Clear();
            for (int i = 0; i < columns; i++) grid.ColumnDefinitions.Add(new ColumnDefinition());
            for (int i = 0; i < grid.Children.Count; i++)
            {
                if (i % columns == 0) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                Grid.SetColumn((FrameworkElement)grid.Children[i], i % columns);
                Grid.SetRow((FrameworkElement)grid.Children[i], i / columns);
            }
        }
        Arrange(lightingScroll.ActualWidth - 12);
        grid.SizeChanged += (_, e) => Arrange(e.NewSize.Width);
        PaintTiles();
        return grid;
    }

    void PaintTiles()
    {
        double time = Environment.TickCount64 / 1000d;
        for (byte mode = 0; mode < tiles.Count; mode++)
        {
            // Show the colour movement of hue-only modes even in a monochrome profile.
            var light = draft with { Mode = mode, Level = 5,
                Rainbow = draft.Rainbow || mode is 6 or 8 or 11 or 12 or 16 or 18 };
            for (int i = 0; i < pixels.Length; i += 4)
            {
                pixels[i] = 23;
                pixels[i + 1] = 18;
                pixels[i + 2] = 16;
                pixels[i + 3] = 255;
            }
            for (int row = 0; row < 6; row++)
            for (int col = 0; col < 11; col++)
            {
                int color = LightingPreview.Sample(light, (col + .5) / 11, (row + .5) / 6, time);
                for (int y = 0; y < 6; y++)
                for (int x = 0; x < 6; x++)
                {
                    if ((x == 0 || x == 5) && (y == 0 || y == 5)) continue;
                    int offset = ((row * 8 + y) * 86 + col * 8 + x) * 4;
                    for (int c = 0; c < 3; c++)
                        pixels[offset + c] = (byte)(28 + ((color >> (8 * c)) & 255) * 227 / 255);
                    pixels[offset + 3] = 255;
                }
            }
            using var stream = tiles[mode].PixelBuffer.AsStream();
            stream.Write(pixels);
            tiles[mode].Invalidate();
        }
    }
}
